import AppKit
import Testing
@testable import BreezeVoice

@Test func dragThresholdDistinguishesTapFromDrag() {
    #expect(OrbWindowPositioner.dragThreshold == 4.0)

    // Sub-threshold movements should count as tap, not drag
    #expect(!OrbWindowPositioner.isDrag(delta: .zero))
    #expect(!OrbWindowPositioner.isDrag(delta: CGSize(width: 3.9, height: 0)))
    #expect(!OrbWindowPositioner.isDrag(delta: CGSize(width: 0, height: -3.99)))
    #expect(!OrbWindowPositioner.isDrag(delta: CGSize(width: 2.8, height: 2.8))) // ~3.96pt

    // At or above 4pt should count as drag (cardinal, negative, and diagonal)
    #expect(OrbWindowPositioner.isDrag(delta: CGSize(width: 4.0, height: 0)))
    #expect(OrbWindowPositioner.isDrag(delta: CGSize(width: -4.0, height: 0)))
    #expect(OrbWindowPositioner.isDrag(delta: CGSize(width: 0, height: 4.0)))
    #expect(OrbWindowPositioner.isDrag(delta: CGSize(width: 3.0, height: 3.0))) // ~4.24pt
    #expect(OrbWindowPositioner.isDrag(delta: CGSize(width: -2.5, height: -3.2))) // ~4.06pt
}

@Test func singleScreenClampingKeepsOrbVisibleInsideBounds() {
    let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let panelSize = NSSize(width: 320, height: 270)

    // Interior position stays unchanged
    let inside = OrbWindowPositioner.clamp(
        origin: NSPoint(x: 500, y: 300),
        panelSize: panelSize,
        screenFrames: [screen]
    )
    #expect(inside == NSPoint(x: 500, y: 300))

    // Far left/bottom clamps while keeping orb center comfortably inside screen
    let farBottomLeft = OrbWindowPositioner.clamp(
        origin: NSPoint(x: -500, y: -300),
        panelSize: panelSize,
        screenFrames: [screen]
    )
    #expect(farBottomLeft.x == -60)
    #expect(farBottomLeft.y == 0)
    #expect(farBottomLeft.x + panelSize.width / 2 >= screen.minX + 56)

    // Far right/top clamps while keeping orb center inside screen and vertical chrome unclipped
    let farTopRight = OrbWindowPositioner.clamp(
        origin: NSPoint(x: 2000, y: 1200),
        panelSize: panelSize,
        screenFrames: [screen]
    )
    #expect(farTopRight.x == screen.maxX - panelSize.width + 60)
    #expect(farTopRight.y == screen.maxY - panelSize.height)
    #expect(farTopRight.x + panelSize.width / 2 <= screen.maxX - 56)
}

@Test func multiScreenClampingPreservesSecondaryDisplayPosition() {
    let primary = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let rightDisplay = NSRect(x: 1440, y: 0, width: 1920, height: 1080)
    let leftDisplay = NSRect(x: -1920, y: 0, width: 1920, height: 1080)
    let panelSize = NSSize(width: 320, height: 270)
    let screens = [primary, rightDisplay, leftDisplay]

    // Dragging onto right secondary display stays on right display (never snaps back to primary)
    let onRight = OrbWindowPositioner.clamp(
        origin: NSPoint(x: 2100, y: 500),
        panelSize: panelSize,
        screenFrames: screens
    )
    #expect(onRight == NSPoint(x: 2100, y: 500))

    // Overshooting past right edge of secondary clamps to secondary's right edge, not primary
    let pastRightEdge = OrbWindowPositioner.clamp(
        origin: NSPoint(x: 4200, y: 1500),
        panelSize: panelSize,
        screenFrames: screens
    )
    #expect(pastRightEdge.x == rightDisplay.maxX - panelSize.width + 60)
    #expect(pastRightEdge.y == rightDisplay.maxY - panelSize.height)

    // Dragging onto left display (negative coordinates) stays on left display
    let onLeft = OrbWindowPositioner.clamp(
        origin: NSPoint(x: -1200, y: 400),
        panelSize: panelSize,
        screenFrames: screens
    )
    #expect(onLeft == NSPoint(x: -1200, y: 400))

    // Overshooting past left edge of left display clamps to left display's left edge
    let pastLeftEdge = OrbWindowPositioner.clamp(
        origin: NSPoint(x: -2600, y: -100),
        panelSize: panelSize,
        screenFrames: screens
    )
    #expect(pastLeftEdge.x == leftDisplay.minX - 60)
    #expect(pastLeftEdge.y == leftDisplay.minY)
}

@Test func restoredOriginValidatesAgainstConnectedScreensAndFallsBackWhenDisconnected() {
    let primary = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let secondary = NSRect(x: 1440, y: 0, width: 1920, height: 1080)
    let panelSize = NSSize(width: 320, height: 270)
    let savedOnSecondary = NSPoint(x: 2000, y: 420)

    // While secondary display is connected, saved coordinates restore directly onto secondary
    let restoredConnected = OrbWindowPositioner.resolveRestoredOrigin(
        saved: savedOnSecondary,
        panelSize: panelSize,
        screenFrames: [primary, secondary],
        primaryScreenFrame: primary
    )
    #expect(restoredConnected == savedOnSecondary)

    // After secondary display is unplugged, falls back to primary bottom-right corner
    let restoredDisconnected = OrbWindowPositioner.resolveRestoredOrigin(
        saved: savedOnSecondary,
        panelSize: panelSize,
        screenFrames: [primary],
        primaryScreenFrame: primary
    )
    let expectedDefault = OrbWindowPositioner.defaultOrigin(
        panelSize: panelSize,
        primaryScreenFrame: primary
    )
    #expect(restoredDisconnected == expectedDefault)
    #expect(restoredDisconnected == NSPoint(x: primary.maxX - panelSize.width - 36, y: primary.minY + 48))

    // Missing saved origin also falls back to default bottom-right
    let restoredNil = OrbWindowPositioner.resolveRestoredOrigin(
        saved: nil,
        panelSize: panelSize,
        screenFrames: [primary],
        primaryScreenFrame: primary
    )
    #expect(restoredNil == expectedDefault)
}
