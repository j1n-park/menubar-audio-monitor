import Foundation
import AudioToolbox
import CoreAudio
import OSLog
import os.lock

final class AudioBridgeEngine {
    private let logger = Logger(subsystem: "MenuBarAudioMonitor", category: "AudioBridgeEngine")

    private let inputDeviceID: AudioObjectID
    private let outputDeviceID: AudioObjectID
    private let channels: UInt32
    private let maxFramesPerSlice: UInt32

    private var gain: Float
    private var inputSampleRate: Double
    private var outputSampleRate: Double

    private var inputUnit: AudioUnit?
    private var outputUnit: AudioUnit?
    private var inputStreamFormat: AudioStreamBasicDescription
    private var outputStreamFormat: AudioStreamBasicDescription

    private var ringBuffer: FloatRingBuffer

    private var scratchFrames: Int
    private var scratchBuffer: UnsafeMutablePointer<Float>
    private var outputScratchBuffer: UnsafeMutablePointer<Float>
    private var planarScratchBuffer: UnsafeMutablePointer<Float>
    private var inputRenderBufferListStorage: UnsafeMutableRawPointer?
    private var inputRenderBufferList: UnsafeMutablePointer<AudioBufferList>?

    private var hasReportedRealtimeError = false
    private let inputElement: UInt32 = 1
    private var resamplePhase: Double = 0
    private var expectedOutputFrames: Int = 512

    var onRuntimeError: ((String) -> Void)?

    struct LatencyStats {
        let bufferedFrames: Int
        let milliseconds: Double
        let inputSampleRate: Double
        let outputSampleRate: Double
    }

    init(
        inputDeviceID: AudioObjectID,
        outputDeviceID: AudioObjectID,
        monitorGain: Float,
        preferredChannels: UInt32 = 2,
        preferredMaxFramesPerSlice: UInt32 = 8192
    ) {
        self.inputDeviceID = inputDeviceID
        self.outputDeviceID = outputDeviceID
        self.channels = preferredChannels
        self.maxFramesPerSlice = preferredMaxFramesPerSlice
        self.gain = max(0.0, min(monitorGain, 50.0))

        let nominalInputRate = nominalSampleRate(for: inputDeviceID)
        let nominalOutputRate = nominalSampleRate(for: outputDeviceID)
        inputSampleRate = nominalInputRate ?? 48_000
        outputSampleRate = nominalOutputRate ?? 48_000

        if nominalInputRate == nil || nominalOutputRate == nil {
            logger.notice(
                "Nominal sample rate lookup incomplete. input=\(self.inputSampleRate, privacy: .public) output=\(self.outputSampleRate, privacy: .public)"
            )
        } else if abs(inputSampleRate - outputSampleRate) >= 0.001 {
            logger.notice(
                "Sample-rate mismatch input=\(self.inputSampleRate, privacy: .public) output=\(self.outputSampleRate, privacy: .public). Keeping native rates per device."
            )
        }

        inputStreamFormat = Self.makeFloatNonInterleavedFormat(
            sampleRate: inputSampleRate,
            channels: preferredChannels
        )
        outputStreamFormat = Self.makeFloatNonInterleavedFormat(
            sampleRate: outputSampleRate,
            channels: preferredChannels
        )

        scratchFrames = Int(max(preferredMaxFramesPerSlice, 4096))
        scratchBuffer = UnsafeMutablePointer<Float>.allocate(capacity: scratchFrames * Int(preferredChannels))
        scratchBuffer.initialize(repeating: 0, count: scratchFrames * Int(preferredChannels))
        outputScratchBuffer = UnsafeMutablePointer<Float>.allocate(capacity: scratchFrames * Int(preferredChannels))
        outputScratchBuffer.initialize(repeating: 0, count: scratchFrames * Int(preferredChannels))
        planarScratchBuffer = UnsafeMutablePointer<Float>.allocate(capacity: scratchFrames * Int(preferredChannels))
        planarScratchBuffer.initialize(repeating: 0, count: scratchFrames * Int(preferredChannels))

        let inputBufferListSize = MemoryLayout<AudioBufferList>.size
            + (Int(preferredChannels) - 1) * MemoryLayout<AudioBuffer>.size
        let rawBufferList = UnsafeMutableRawPointer.allocate(
            byteCount: inputBufferListSize,
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        inputRenderBufferListStorage = rawBufferList
        inputRenderBufferList = rawBufferList.assumingMemoryBound(to: AudioBufferList.self)
        inputRenderBufferList?.pointee.mNumberBuffers = preferredChannels
        if let inputRenderBufferList {
            let buffers = UnsafeMutableAudioBufferListPointer(inputRenderBufferList)
            for channel in 0..<Int(preferredChannels) {
                buffers[channel] = AudioBuffer(
                    mNumberChannels: 1,
                    mDataByteSize: UInt32(scratchFrames * MemoryLayout<Float>.size),
                    mData: planarScratchBuffer.advanced(by: channel * scratchFrames)
                )
            }
        }

        ringBuffer = FloatRingBuffer(
            channels: Int(preferredChannels),
            capacityFrames: Int(max(preferredMaxFramesPerSlice * 16, 16384))
        )
    }

    deinit {
        stop()
        scratchBuffer.deinitialize(count: scratchFrames * Int(channels))
        scratchBuffer.deallocate()
        outputScratchBuffer.deinitialize(count: scratchFrames * Int(channels))
        outputScratchBuffer.deallocate()
        planarScratchBuffer.deinitialize(count: scratchFrames * Int(channels))
        planarScratchBuffer.deallocate()
        inputRenderBufferListStorage?.deallocate()
    }

    func start() throws {
        stop()
        hasReportedRealtimeError = false
        resamplePhase = 0

        inputUnit = try makeHALOutputUnit()
        outputUnit = try makeHALOutputUnit()

        try configureInputUnit()
        try configureOutputUnit()

        if let outputUnit {
            try check(AudioUnitInitialize(outputUnit), context: "AudioUnitInitialize(output)")
        }

        if let inputUnit {
            try check(AudioUnitInitialize(inputUnit), context: "AudioUnitInitialize(input)")
        }

        if let outputUnit {
            try check(AudioOutputUnitStart(outputUnit), context: "AudioOutputUnitStart(output)")
        }

        if let inputUnit {
            try check(AudioOutputUnitStart(inputUnit), context: "AudioOutputUnitStart(input)")
        }

        logger.info(
            "Started audio bridge input=\(self.inputDeviceID, privacy: .public) output=\(self.outputDeviceID, privacy: .public) inputRate=\(self.inputSampleRate, privacy: .public) outputRate=\(self.outputSampleRate, privacy: .public)"
        )
    }

    func stop() {
        if let inputUnit {
            AudioOutputUnitStop(inputUnit)
            AudioUnitUninitialize(inputUnit)
            AudioComponentInstanceDispose(inputUnit)
            self.inputUnit = nil
        }

        if let outputUnit {
            AudioOutputUnitStop(outputUnit)
            AudioUnitUninitialize(outputUnit)
            AudioComponentInstanceDispose(outputUnit)
            self.outputUnit = nil
        }

        ringBuffer.clear()
    }

    func setGain(_ newGain: Float) {
        gain = max(0.0, min(newGain, 50.0))
    }

    func latencyStats() -> LatencyStats {
        let bufferedFrames = ringBuffer.availableFrameCount()
        let milliseconds = (Double(bufferedFrames) / inputSampleRate) * 1000.0
        return LatencyStats(
            bufferedFrames: bufferedFrames,
            milliseconds: milliseconds,
            inputSampleRate: inputSampleRate,
            outputSampleRate: outputSampleRate
        )
    }

    private func makeHALOutputUnit() throws -> AudioUnit {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )

        guard let component = AudioComponentFindNext(nil, &description) else {
            throw AudioBridgeError("HAL output component not found")
        }

        var unit: AudioUnit?
        try check(AudioComponentInstanceNew(component, &unit), context: "AudioComponentInstanceNew")
        guard let unit else {
            throw AudioBridgeError("Unable to create audio unit")
        }

        return unit
    }

    private func configureInputUnit() throws {
        guard let inputUnit else { throw AudioBridgeError("Input unit unavailable") }

        var enableIO: UInt32 = 1
        var disableIO: UInt32 = 0
        var shouldAllocateBuffer: UInt32 = 0
        var deviceID = inputDeviceID
        var maxFrames = maxFramesPerSlice

        var callback = AURenderCallbackStruct(
            inputProc: inputCaptureCallback,
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )

        try check(
            AudioUnitSetProperty(
                inputUnit,
                kAudioOutputUnitProperty_EnableIO,
                kAudioUnitScope_Input,
                1,
                &enableIO,
                UInt32(MemoryLayout<UInt32>.size)
            ),
            context: "Enable input on input unit"
        )

        try check(
            AudioUnitSetProperty(
                inputUnit,
                kAudioOutputUnitProperty_EnableIO,
                kAudioUnitScope_Output,
                0,
                &disableIO,
                UInt32(MemoryLayout<UInt32>.size)
            ),
            context: "Disable output on input unit"
        )

        try check(
            AudioUnitSetProperty(
                inputUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &deviceID,
                UInt32(MemoryLayout<AudioObjectID>.size)
            ),
            context: "Set input unit device"
        )

        try check(
            AudioUnitSetProperty(
                inputUnit,
                kAudioUnitProperty_ShouldAllocateBuffer,
                kAudioUnitScope_Output,
                inputElement,
                &shouldAllocateBuffer,
                UInt32(MemoryLayout<UInt32>.size)
            ),
            context: "Disable input unit internal buffer allocation"
        )

        try check(
            AudioUnitSetProperty(
                inputUnit,
                kAudioUnitProperty_MaximumFramesPerSlice,
                kAudioUnitScope_Global,
                0,
                &maxFrames,
                UInt32(MemoryLayout<UInt32>.size)
            ),
            context: "Set max frames on input unit"
        )

        try setInputStreamFormatWithFallback(on: inputUnit)

        try check(
            AudioUnitSetProperty(
                inputUnit,
                kAudioOutputUnitProperty_SetInputCallback,
                kAudioUnitScope_Global,
                0,
                &callback,
                UInt32(MemoryLayout<AURenderCallbackStruct>.size)
            ),
            context: "Set input callback"
        )
    }

    private func configureOutputUnit() throws {
        guard let outputUnit else { throw AudioBridgeError("Output unit unavailable") }

        var enableIO: UInt32 = 1
        var disableIO: UInt32 = 0
        var deviceID = outputDeviceID
        var maxFrames = maxFramesPerSlice

        var callback = AURenderCallbackStruct(
            inputProc: outputRenderCallback,
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )

        try check(
            AudioUnitSetProperty(
                outputUnit,
                kAudioOutputUnitProperty_EnableIO,
                kAudioUnitScope_Output,
                0,
                &enableIO,
                UInt32(MemoryLayout<UInt32>.size)
            ),
            context: "Enable output on output unit"
        )

        try check(
            AudioUnitSetProperty(
                outputUnit,
                kAudioOutputUnitProperty_EnableIO,
                kAudioUnitScope_Input,
                1,
                &disableIO,
                UInt32(MemoryLayout<UInt32>.size)
            ),
            context: "Disable input on output unit"
        )

        try check(
            AudioUnitSetProperty(
                outputUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &deviceID,
                UInt32(MemoryLayout<AudioObjectID>.size)
            ),
            context: "Set output unit device"
        )

        try check(
            AudioUnitSetProperty(
                outputUnit,
                kAudioUnitProperty_MaximumFramesPerSlice,
                kAudioUnitScope_Global,
                0,
                &maxFrames,
                UInt32(MemoryLayout<UInt32>.size)
            ),
            context: "Set max frames on output unit"
        )

        try setOutputStreamFormatWithFallback(on: outputUnit)

        try check(
            AudioUnitSetProperty(
                outputUnit,
                kAudioUnitProperty_SetRenderCallback,
                kAudioUnitScope_Global,
                0,
                &callback,
                UInt32(MemoryLayout<AURenderCallbackStruct>.size)
            ),
            context: "Set output render callback"
        )
    }

    fileprivate func captureInput(
        ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        inTimeStamp: UnsafePointer<AudioTimeStamp>,
        inBusNumber: UInt32,
        inNumberFrames: UInt32
    ) -> OSStatus {
        guard let inputUnit else { return noErr }

        let frames = Int(inNumberFrames)
        if frames <= 0 { return noErr }
        if frames > scratchFrames {
            reportRealtimeErrorOnce(
                "Input callback frame size \(frames) exceeded scratch capacity \(scratchFrames)"
            )
            return noErr
        }

        guard let inputRenderBufferList else { return noErr }
        let dataByteSize = UInt32(frames * MemoryLayout<Float>.size)
        let inputBuffers = UnsafeMutableAudioBufferListPointer(inputRenderBufferList)
        for channel in 0..<Int(channels) {
            inputBuffers[channel].mDataByteSize = dataByteSize
            inputBuffers[channel].mData = UnsafeMutableRawPointer(
                planarScratchBuffer.advanced(by: channel * scratchFrames)
            )
        }

        let status = AudioUnitRender(
            inputUnit,
            ioActionFlags,
            inTimeStamp,
            inputElement,
            inNumberFrames,
            inputRenderBufferList
        )

        guard status == noErr else {
            reportRealtimeErrorOnce(
                "Input render failed (\(osStatusMessage(status))) bus=\(inBusNumber) renderBus=\(inputElement) frames=\(inNumberFrames)"
            )
            return status
        }

        for frame in 0..<frames {
            for channel in 0..<Int(channels) {
                let planar = planarScratchBuffer[(channel * scratchFrames) + frame]
                scratchBuffer[(frame * Int(channels)) + channel] = planar
            }
        }

        ringBuffer.write(scratchBuffer, frames: frames)
        let maxBufferedFrames = max(expectedOutputFrames * 3, 1024)
        ringBuffer.trimTo(maxFrames: maxBufferedFrames)
        return noErr
    }

    fileprivate func renderToOutput(
        inNumberFrames: UInt32,
        ioData: UnsafeMutablePointer<AudioBufferList>?
    ) -> OSStatus {
        guard let ioData else { return noErr }

        let frames = Int(inNumberFrames)
        if frames <= 0 { return noErr }
        expectedOutputFrames = frames
        if frames > scratchFrames {
            reportRealtimeErrorOnce(
                "Output callback frame size \(frames) exceeded scratch capacity \(scratchFrames)"
            )
            return noErr
        }

        let buffers = UnsafeMutableAudioBufferListPointer(ioData)
        guard let firstBuffer = buffers.first else {
            return noErr
        }
        let isInterleaved = buffers.count == 1
        let interleaved = outputScratchBuffer
        let ratio = inputSampleRate / outputSampleRate
        let framesRead = ringBuffer.readResampled(
            interleaved,
            outputFrames: frames,
            ratio: ratio,
            phase: &resamplePhase
        )

        if framesRead < frames {
            let zeroStart = interleaved.advanced(by: framesRead * Int(channels))
            zeroStart.initialize(repeating: 0, count: (frames - framesRead) * Int(channels))
        }

        let sampleCount = frames * Int(channels)
        let localGain = gain
        var peak: Float = 0
        for i in 0..<sampleCount {
            let sample = interleaved[i] * localGain
            interleaved[i] = sample
            peak = max(peak, abs(sample))
        }

        if peak > 1.0 {
            let attenuation = 1.0 / peak
            for i in 0..<sampleCount {
                interleaved[i] *= attenuation
            }
        }

        if isInterleaved {
            guard let outputData = firstBuffer.mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            outputData.update(from: interleaved, count: sampleCount)
        } else {
            for channel in 0..<buffers.count {
                guard let channelData = buffers[channel].mData?.assumingMemoryBound(to: Float.self) else {
                    continue
                }
                for frame in 0..<frames {
                    let sourceIndex = frame * Int(channels) + min(channel, Int(channels) - 1)
                    channelData[frame] = interleaved[sourceIndex]
                }
            }
        }

        return noErr
    }

    private func reportRealtimeErrorOnce(_ message: String) {
        guard !hasReportedRealtimeError else { return }
        hasReportedRealtimeError = true
        guard let onRuntimeError else { return }

        DispatchQueue.main.async {
            onRuntimeError(message)
        }
    }

    private func check(_ status: OSStatus, context: String) throws {
        guard status == noErr else {
            throw AudioBridgeError("\(context) failed (\(osStatusMessage(status)))")
        }
    }

    private func setInputStreamFormatWithFallback(on inputUnit: AudioUnit) throws {
        var format = inputStreamFormat
        let status = AudioUnitSetProperty(
            inputUnit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Output,
            1,
            &format,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        )

        if status == noErr {
            return
        }

        if status == kAudioUnitErr_CannotDoInCurrentContext,
           var current = currentStreamFormat(unit: inputUnit, scope: kAudioUnitScope_Output, bus: 1) {
            format.mSampleRate = current.mSampleRate
            current.mSampleRate = format.mSampleRate
            let retryStatus = AudioUnitSetProperty(
                inputUnit,
                kAudioUnitProperty_StreamFormat,
                kAudioUnitScope_Output,
                1,
                &format,
                UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            )
            if retryStatus == noErr {
                inputSampleRate = format.mSampleRate
                inputStreamFormat = format
                return
            }
            try check(retryStatus, context: "Set stream format on input unit (fallback)")
            return
        }

        try check(status, context: "Set stream format on input unit")
    }

    private func setOutputStreamFormatWithFallback(on outputUnit: AudioUnit) throws {
        var format = outputStreamFormat
        let status = AudioUnitSetProperty(
            outputUnit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input,
            0,
            &format,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        )

        if status == noErr {
            return
        }

        if status == kAudioUnitErr_CannotDoInCurrentContext,
           var current = currentStreamFormat(unit: outputUnit, scope: kAudioUnitScope_Input, bus: 0) {
            format.mSampleRate = current.mSampleRate
            current.mSampleRate = format.mSampleRate
            let retryStatus = AudioUnitSetProperty(
                outputUnit,
                kAudioUnitProperty_StreamFormat,
                kAudioUnitScope_Input,
                0,
                &format,
                UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            )
            if retryStatus == noErr {
                outputSampleRate = format.mSampleRate
                outputStreamFormat = format
                return
            }
            try check(retryStatus, context: "Set stream format on output unit (fallback)")
            return
        }

        try check(status, context: "Set stream format on output unit")
    }

    private func currentStreamFormat(
        unit: AudioUnit,
        scope: AudioUnitScope,
        bus: AudioUnitElement
    ) -> AudioStreamBasicDescription? {
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioUnitGetProperty(
            unit,
            kAudioUnitProperty_StreamFormat,
            scope,
            bus,
            &format,
            &size
        )
        guard status == noErr else { return nil }
        return format
    }

    private static func makeFloatNonInterleavedFormat(
        sampleRate: Double,
        channels: UInt32
    ) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: UInt32(MemoryLayout<Float>.size),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(MemoryLayout<Float>.size),
            mChannelsPerFrame: channels,
            mBitsPerChannel: UInt32(MemoryLayout<Float>.size * 8),
            mReserved: 0
        )
    }
}

private final class FloatRingBuffer {
    private let channels: Int
    private let capacityFrames: Int
    private var storage: [Float]

    private var readFrameIndex = 0
    private var writeFrameIndex = 0
    private var availableFrames = 0
    private var lock = os_unfair_lock_s()

    init(channels: Int, capacityFrames: Int) {
        self.channels = channels
        self.capacityFrames = max(capacityFrames, 2048)
        self.storage = Array(repeating: 0, count: self.capacityFrames * channels)
    }

    func clear() {
        os_unfair_lock_lock(&lock)
        readFrameIndex = 0
        writeFrameIndex = 0
        availableFrames = 0
        os_unfair_lock_unlock(&lock)
    }

    func write(_ input: UnsafePointer<Float>, frames: Int) {
        guard frames > 0 else { return }

        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        var framesToWrite = frames
        var source = input

        if framesToWrite >= capacityFrames {
            let skip = framesToWrite - capacityFrames
            source = source.advanced(by: skip * channels)
            framesToWrite = capacityFrames
            readFrameIndex = 0
            writeFrameIndex = 0
            availableFrames = 0
        }

        let overflow = max(0, (availableFrames + framesToWrite) - capacityFrames)
        if overflow > 0 {
            readFrameIndex = (readFrameIndex + overflow) % capacityFrames
            availableFrames -= overflow
        }

        let firstChunk = min(framesToWrite, capacityFrames - writeFrameIndex)
        let secondChunk = framesToWrite - firstChunk

        copy(from: source, toFrameIndex: writeFrameIndex, frames: firstChunk)
        if secondChunk > 0 {
            copy(from: source.advanced(by: firstChunk * channels), toFrameIndex: 0, frames: secondChunk)
        }

        writeFrameIndex = (writeFrameIndex + framesToWrite) % capacityFrames
        availableFrames += framesToWrite
    }

    func read(_ output: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        guard frames > 0 else { return 0 }

        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        let framesToRead = min(frames, availableFrames)
        guard framesToRead > 0 else { return 0 }

        let firstChunk = min(framesToRead, capacityFrames - readFrameIndex)
        let secondChunk = framesToRead - firstChunk

        copy(fromFrameIndex: readFrameIndex, to: output, frames: firstChunk)
        if secondChunk > 0 {
            copy(fromFrameIndex: 0, to: output.advanced(by: firstChunk * channels), frames: secondChunk)
        }

        readFrameIndex = (readFrameIndex + framesToRead) % capacityFrames
        availableFrames -= framesToRead
        return framesToRead
    }

    func readResampled(
        _ output: UnsafeMutablePointer<Float>,
        outputFrames: Int,
        ratio: Double,
        phase: inout Double
    ) -> Int {
        guard outputFrames > 0 else { return 0 }
        let safeRatio = max(ratio, 0.0001)

        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        guard availableFrames >= 2 else { return 0 }

        let availableForInterpolation = Double(availableFrames - 2)
        if availableForInterpolation < phase { return 0 }

        let maxFramesFromAvailable = Int(floor((availableForInterpolation - phase) / safeRatio)) + 1
        let framesToProduce = max(0, min(outputFrames, maxFramesFromAvailable))
        guard framesToProduce > 0 else { return 0 }

        for outFrame in 0..<framesToProduce {
            let inputPosition = phase + (Double(outFrame) * safeRatio)
            let idx0 = Int(floor(inputPosition))
            let idx1 = idx0 + 1
            let frac = Float(inputPosition - Double(idx0))

            for channel in 0..<channels {
                let s0 = sample(relativeFrame: idx0, channel: channel)
                let s1 = sample(relativeFrame: idx1, channel: channel)
                output[(outFrame * channels) + channel] = s0 + ((s1 - s0) * frac)
            }
        }

        let advanced = phase + (Double(framesToProduce) * safeRatio)
        let consumedFrames = Int(floor(advanced))
        if consumedFrames > 0 {
            readFrameIndex = (readFrameIndex + consumedFrames) % capacityFrames
            availableFrames -= consumedFrames
        }

        phase = advanced - Double(consumedFrames)
        return framesToProduce
    }

    func trimTo(maxFrames: Int) {
        guard maxFrames >= 0 else { return }

        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        let overflow = max(0, availableFrames - maxFrames)
        guard overflow > 0 else { return }

        readFrameIndex = (readFrameIndex + overflow) % capacityFrames
        availableFrames -= overflow
    }

    func availableFrameCount() -> Int {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return availableFrames
    }

    private func copy(from input: UnsafePointer<Float>, toFrameIndex frameIndex: Int, frames: Int) {
        guard frames > 0 else { return }
        let sampleCount = frames * channels
        let offset = frameIndex * channels

        storage.withUnsafeMutableBufferPointer { buffer in
            guard let dest = buffer.baseAddress?.advanced(by: offset) else { return }
            dest.update(from: input, count: sampleCount)
        }
    }

    private func copy(fromFrameIndex frameIndex: Int, to output: UnsafeMutablePointer<Float>, frames: Int) {
        guard frames > 0 else { return }
        let sampleCount = frames * channels
        let offset = frameIndex * channels

        storage.withUnsafeBufferPointer { buffer in
            guard let source = buffer.baseAddress?.advanced(by: offset) else { return }
            output.update(from: source, count: sampleCount)
        }
    }

    private func sample(relativeFrame: Int, channel: Int) -> Float {
        let frameIndex = (readFrameIndex + relativeFrame) % capacityFrames
        return storage[(frameIndex * channels) + channel]
    }
}

private struct AudioBridgeError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

private func inputCaptureCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let engine = Unmanaged<AudioBridgeEngine>.fromOpaque(inRefCon).takeUnretainedValue()
    return engine.captureInput(
        ioActionFlags: ioActionFlags,
        inTimeStamp: inTimeStamp,
        inBusNumber: inBusNumber,
        inNumberFrames: inNumberFrames
    )
}

private func outputRenderCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let engine = Unmanaged<AudioBridgeEngine>.fromOpaque(inRefCon).takeUnretainedValue()
    return engine.renderToOutput(
        inNumberFrames: inNumberFrames,
        ioData: ioData
    )
}
