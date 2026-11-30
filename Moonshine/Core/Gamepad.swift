//
//  Gamepad.swift
//  Moonshine
//
//  Reads game controllers (and a hardware keyboard) every frame and turns
//  presses into navigation events, with auto-repeat on held directions.
//  Polling instead of value-changed handlers keeps working after the stream
//  view installs its own handlers on the controllers.
//

import Combine
import GameController
import QuartzCore
import UIKit

enum PadButton: Hashable {
    case up, down, left, right
    case a, b, x, y
    case l1, r1, l2, r2
    case menu, options

    var isDirection: Bool {
        switch self {
        case .up, .down, .left, .right: return true
        default: return false
        }
    }
}

final class Gamepad: NSObject, ObservableObject {
    static let shared = Gamepad()

    /// Navigation events, delivered on the main thread.
    let events = PassthroughSubject<PadButton, Never>()

    @Published private(set) var isConnected = false
    @Published private(set) var controllerName: String?

    /// Set while streaming: the stream owns the controllers then.
    private(set) var isSuspended = false

    private var link: CADisplayLink?
    private var previous: Set<PadButton> = []
    private var nextRepeat: [PadButton: CFTimeInterval] = [:]

    private let firstRepeatDelay: CFTimeInterval = 0.38
    private let repeatInterval: CFTimeInterval = 0.11
    private let stickThreshold: Float = 0.55

    private override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(controllersChanged),
                           name: .GCControllerDidConnect, object: nil)
        center.addObserver(self, selector: #selector(controllersChanged),
                           name: .GCControllerDidDisconnect, object: nil)
        controllersChanged()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func suspend() {
        isSuspended = true
        nextRepeat.removeAll()
    }

    /// Buttons still held when coming back from the stream are ignored
    /// until they are released.
    func resume() {
        previous = pressedButtons()
        nextRepeat.removeAll()
        isSuspended = false
    }

    #if DEBUG
    /// QAHarness: a virtual controller, for presses sent from the Mac.
    private var virtualController = false
    func simulateConnected() {
        virtualController = true
        isConnected = true
    }
    #endif

    @objc private func controllersChanged() {
        let controllers = GCController.controllers()
        isConnected = !controllers.isEmpty
        #if DEBUG
        if virtualController { isConnected = true }
        #endif
        controllerName = controllers.first?.vendorName
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard !isSuspended else { return }
        let now = pressedButtons()
        let t = link.timestamp
        for button in now {
            if !previous.contains(button) {
                events.send(button)
                if button.isDirection { nextRepeat[button] = t + firstRepeatDelay }
            } else if let due = nextRepeat[button], t >= due {
                events.send(button)
                nextRepeat[button] = t + repeatInterval
            }
        }
        for button in previous.subtracting(now) {
            nextRepeat[button] = nil
        }
        previous = now
    }

    private func pressedButtons() -> Set<PadButton> {
        var set = Set<PadButton>()
        for controller in GCController.controllers() {
            if let pad = controller.extendedGamepad {
                read(dpad: pad.dpad, into: &set)
                read(stick: pad.leftThumbstick, into: &set)
                if pad.buttonA.isPressed { set.insert(.a) }
                if pad.buttonB.isPressed { set.insert(.b) }
                if pad.buttonX.isPressed { set.insert(.x) }
                if pad.buttonY.isPressed { set.insert(.y) }
                if pad.leftShoulder.isPressed { set.insert(.l1) }
                if pad.rightShoulder.isPressed { set.insert(.r1) }
                if pad.leftTrigger.isPressed { set.insert(.l2) }
                if pad.rightTrigger.isPressed { set.insert(.r2) }
                if pad.buttonMenu.isPressed { set.insert(.menu) }
                if pad.buttonOptions?.isPressed == true { set.insert(.options) }
            } else if let pad = controller.microGamepad {
                read(dpad: pad.dpad, into: &set)
                if pad.buttonA.isPressed { set.insert(.a) }
                if pad.buttonX.isPressed { set.insert(.b) }
                if pad.buttonMenu.isPressed { set.insert(.menu) }
            }
        }
        if let keyboard = GCKeyboard.coalesced?.keyboardInput {
            let map: [(GCKeyCode, PadButton)] = [
                (.upArrow, .up), (.downArrow, .down), (.leftArrow, .left), (.rightArrow, .right),
                (.returnOrEnter, .a), (.spacebar, .a), (.escape, .b), (.deleteOrBackspace, .b),
                (.keyX, .x), (.keyY, .y), (.keyQ, .l1), (.keyE, .r1), (.tab, .menu),
            ]
            for (code, button) in map where keyboard.button(forKeyCode: code)?.isPressed == true {
                set.insert(button)
            }
        }
        return set
    }

    private func read(dpad: GCControllerDirectionPad, into set: inout Set<PadButton>) {
        if dpad.up.isPressed { set.insert(.up) }
        if dpad.down.isPressed { set.insert(.down) }
        if dpad.left.isPressed { set.insert(.left) }
        if dpad.right.isPressed { set.insert(.right) }
    }

    private func read(stick: GCControllerDirectionPad, into set: inout Set<PadButton>) {
        let x = stick.xAxis.value, y = stick.yAxis.value
        // Only the dominant axis counts, so diagonals do not move twice.
        if abs(x) >= abs(y) {
            if x > stickThreshold { set.insert(.right) }
            if x < -stickThreshold { set.insert(.left) }
        } else {
            if y > stickThreshold { set.insert(.up) }
            if y < -stickThreshold { set.insert(.down) }
        }
    }
}
