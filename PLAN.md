# MenuBarAudioMonitor Plan

## 1. Scope

Build a macOS menu bar app that:

- lets the user choose an input device
- lets the user choose an output device
- monitors the selected input to the selected output in real time
- provides per-app monitor volume control
- persists last-used settings

Not in scope:

- recording
- waveform or level meter
- app-specific routing
- virtual device creation
- FaceTime automation
- hotkeys
- launch at login
- App Store hardening

## 2. Milestones

### Milestone 1 — App skeleton

Deliver:

- SwiftUI macOS app
- `MenuBarExtra`
- `AppState`
- placeholder menu UI

Acceptance:

- app appears in menu bar
- menu opens
- toggle, input picker, output picker, slider, quit item render

### Milestone 2 — Device enumeration

Deliver:

- `DeviceManager`
- Core Audio HAL device enumeration
- input/output filtering
- friendly device names

Acceptance:

- available input devices appear in input picker
- available output devices appear in output picker

### Milestone 3 — Settings persistence

Deliver:

- `SettingsStore`
- persist selected input device
- persist selected output device
- persist monitor gain

Acceptance:

- app restores saved selections and gain on relaunch
- invalid saved devices fall back cleanly

### Milestone 4 — Minimal audio bridge

Deliver:

- `AudioBridgeEngine`
- selected input → selected output real-time monitoring
- local gain control

Acceptance:

- audible monitoring works
- start/stop works reliably
- no crash on repeated start/stop cycles

### Milestone 5 — UI wiring

Deliver:

- menu controls connected to engine
- toggle starts/stops monitoring
- input/output changes rebuild engine
- gain slider updates live

Acceptance:

- app fully usable from menu bar without code changes

### Milestone 6 — Device change handling

Deliver:

- listeners for device topology changes
- refresh device lists dynamically
- stop engine if selected device disappears
- update status messages

Acceptance:

- unplugging/removing devices does not crash app
- status reflects missing input/output correctly

### Milestone 7 — Latency and quality tuning

Deliver:

- low-latency buffer sizing
- sample-rate mismatch handling
- clipping prevention
- diagnostics logging

Acceptance:

- stable at preferred low-latency settings where possible
- clean fallback if unstable
- no audible clipping at default settings

### Milestone 8 — Packaging polish

Deliver:

- final app icon
- `LSUIElement` configuration for menu bar only behavior
- cleaner status text
- basic versioning cleanup

Acceptance:

- app behaves like a polished menu bar utility

## 3. Architecture

### `MenuBarAudioMonitorApp`

Responsibilities:

- app entry point
- boot state
- create menu bar UI
- initialize managers
- restore settings

### `AppState`

Responsibilities:

- hold current UI and engine state

Fields:

- `isMonitoring`
- `selectedInputDeviceID`
- `selectedOutputDeviceID`
- `monitorGain`
- `status`
- `availableInputs`
- `availableOutputs`

### `DeviceManager`

Responsibilities:

- enumerate audio devices
- classify input/output devices
- provide names and IDs
- observe device changes
- validate saved selections

### `AudioBridgeEngine`

Responsibilities:

- open selected input device
- open selected output device
- stream audio input to output
- apply local gain
- start/stop cleanly
- rebuild on device changes

### `SettingsStore`

Responsibilities:

- save and restore selected input/output/gain

### `StatusMenuView`

Responsibilities:

- render menu UI
- bind controls to `AppState`

## 4. Core behaviors

### Launch

- enumerate devices
- restore saved input/output/gain
- validate saved devices
- populate menu state

### Start monitoring

- validate selected input/output
- build audio bridge
- start engine
- set status to monitoring

### Stop monitoring

- stop engine
- release audio graph/resources
- set status to ready

### Input or output change while monitoring

- stop engine
- rebuild with new devices
- restart automatically

### Missing device

- stop engine
- preserve selection if useful
- show error status

## 5. Audio engine rules

- stereo only for v1
- use local software gain only
- do not change system output volume
- keep audio callback path allocation-free
- avoid locks on the real-time thread
- minimize format conversion
- prefer matched sample rates
- prefer low-latency buffer sizes

## 6. UI contents

Menu items:

- monitoring toggle
- input device picker
- output device picker
- volume slider
- status text
- quit

Status values:

- `Ready`
- `Monitoring`
- `Input device missing`
- `Output device missing`
- `Audio engine error`

## 7. Suggested file layout

```text
MenuBarAudioMonitor/
  MenuBarAudioMonitorApp.swift
  AppState.swift
  UI/
    StatusMenuView.swift
  Audio/
    DeviceManager.swift
    AudioBridgeEngine.swift
    AudioDeviceInfo.swift
    CoreAudioHelpers.swift
  Persistence/
    SettingsStore.swift
  Resources/
    Info.plist
    Assets.xcassets
```

## 8. Implementation order

1. create app skeleton and menu bar UI
2. implement device enumeration
3. implement settings persistence
4. implement minimal audio bridge
5. wire UI to engine
6. add device change handling
7. tune latency and stability
8. polish packaging

## 9. Acceptance test checklist

### Functional

- select input and output
- start monitoring
- stop monitoring
- change input while idle
- change output while idle
- change input while monitoring
- change output while monitoring
- quit while monitoring
- relaunch and restore settings

### Failure cases

- selected input removed while monitoring
- selected output removed while monitoring
- invalid saved device IDs on launch

### Quality

- monitor gain affects only monitored signal
- no clipping at default settings
- stable with common devices including BlackHole 2ch

## 10. Final constraint

Implement v1 only as a small menu bar input monitor utility. Do not expand into recording, routing, taps, or virtual device management until all milestones above are complete and stable.
