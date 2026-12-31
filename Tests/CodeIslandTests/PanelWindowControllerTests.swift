import AppKit
import XCTest
@testable import CodeIsland

final class PanelWindowControllerTests: XCTestCase {
    func testScreenHopMotionUsesMoreVisibleTiming() {
        let motion = PanelWindowController.screenHopMotion()

        XCTAssertEqual(motion.outgoingOffset, 18)
        XCTAssertEqual(motion.incomingOffset, 30)
        XCTAssertEqual(motion.fadeOutDuration, 0.14, accuracy: 0.001)
        XCTAssertEqual(motion.incomingPauseDuration, 0.06, accuracy: 0.001)
        XCTAssertEqual(motion.fadeInDuration, 0.34, accuracy: 0.001)
    }

    func testScreenHopFramesRetractOldFrameAndDropIntoNewFrame() {
        let oldFrame = NSRect(x: 100, y: 820, width: 420, height: 180)
        let newFrame = NSRect(x: 1800, y: 900, width: 420, height: 180)

        let frames = PanelWindowController.screenHopFrames(
            oldFrame: oldFrame,
            newFrame: newFrame
        )

        XCTAssertEqual(frames.outgoing.origin.x, oldFrame.origin.x)
        XCTAssertEqual(frames.outgoing.origin.y, oldFrame.origin.y + 18)
        XCTAssertEqual(frames.outgoing.size, oldFrame.size)

        XCTAssertEqual(frames.incoming.origin.x, newFrame.origin.x)
        XCTAssertEqual(frames.incoming.origin.y, newFrame.origin.y + 30)
        XCTAssertEqual(frames.incoming.size, newFrame.size)
    }

    @MainActor
    func testSilhouetteStageReprojectsPathsOnBoundsResizeAfterFlight() {
        let host = NSView(frame: .zero)
        let stage = NotchSilhouetteStageView(hostingView: host)
        stage.animationSpeedProvider = { 1.0 }
        stage.reduceMotionProvider = { false }
        stage.frame = NSRect(x: 0, y: 0, width: 640, height: 320)
        stage.layoutSubtreeIfNeeded()

        let collapsed = NotchSilhouetteTarget(
            totalWidth: 260,
            height: 36,
            shoulder: 8,
            bottomRadius: 13,
            offsetX: 0,
            expanded: false,
            usesVibrancy: false,
            strokeOpacity: 0
        )
        let expanded = NotchSilhouetteTarget(
            totalWidth: 580,
            height: 220,
            shoulder: 16,
            bottomRadius: 24,
            offsetX: 0,
            expanded: true,
            usesVibrancy: false,
            strokeOpacity: 0.08
        )

        stage.updateSilhouette(to: collapsed, animated: false)
        stage.updateSilhouette(to: expanded, animated: true)

        // Resize the stage while a flight is installed (or immediately after it):
        // layout() must clear the flight and re-project every shape layer to the new bounds.
        stage.frame = NSRect(x: 0, y: 0, width: 760, height: 480)
        stage.layoutSubtreeIfNeeded()

        XCTAssertFalse(stage.isFlightActive)

        guard let backdropBox = stage.currentBackdropPathBounds,
              let contentMaskBox = stage.currentContentMaskPathBounds else {
            return XCTFail("Expected rendered silhouette paths after bounds resize")
        }

        XCTAssertEqual(backdropBox.maxY, 480, accuracy: 0.5)
        XCTAssertEqual(backdropBox.midX, 380, accuracy: 0.5)
        XCTAssertEqual(backdropBox.width, 580, accuracy: 0.5)
        XCTAssertEqual(backdropBox.height, 220, accuracy: 0.5)

        XCTAssertEqual(contentMaskBox.maxY, 480, accuracy: 0.5)
        XCTAssertEqual(contentMaskBox.midX, 380, accuracy: 0.5)
    }

    func testPanelSurfaceTuningKeepsDarkContrastAcrossOpacityRange() {
        let low = PanelSurfaceTuning.liquidGlassScrimAlphas(opacity: 0.25)
        let mid = PanelSurfaceTuning.liquidGlassScrimAlphas(opacity: 0.78)
        let high = PanelSurfaceTuning.liquidGlassScrimAlphas(opacity: 1.00)

        // Top notch bezel must stay dark enough to blend cleanly into hardware notch
        XCTAssertGreaterThanOrEqual(low.top, 0.60)
        XCTAssertLessThan(low.mid, mid.mid)
        XCTAssertLessThan(mid.mid, high.mid)
        XCTAssertLessThan(low.bottom, high.bottom)

        let lowTint = PanelSurfaceTuning.liquidGlassTintAlpha(opacity: 0.25)
        let highTint = PanelSurfaceTuning.liquidGlassTintAlpha(opacity: 1.00)
        XCTAssertGreaterThanOrEqual(lowTint, 0.18)
        XCTAssertLessThan(lowTint, highTint)
        XCTAssertLessThanOrEqual(highTint, 0.90)
    }

    @MainActor
    func testSilhouetteStageBoundsGlassSurfaceAndSkipsFlightOnAppearanceOnlyUpdate() {
        let host = NSView(frame: .zero)
        let stage = NotchSilhouetteStageView(hostingView: host)
        stage.animationSpeedProvider = { 1.0 }
        stage.reduceMotionProvider = { false }
        stage.frame = NSRect(x: 0, y: 0, width: 680, height: 800)
        stage.layoutSubtreeIfNeeded()

        let expanded = NotchSilhouetteTarget(
            totalWidth: 640,
            height: 180,
            shoulder: 16,
            bottomRadius: 20,
            offsetX: 0,
            expanded: true,
            usesVibrancy: true,
            strokeOpacity: 0.24,
            materialMode: .liquidGlass,
            panelOpacity: 0.78
        )
        stage.updateSilhouette(to: expanded, animated: false)

        if let surfaceFrame = stage.currentGlassSurfaceFrame {
            XCTAssertEqual(surfaceFrame.width, 640, accuracy: 2.0)
            XCTAssertEqual(surfaceFrame.height, 180, accuracy: 2.0)
            XCTAssertEqual(surfaceFrame.maxY, 800, accuracy: 2.0)
        }

        // Changing opacity or material alone must NOT launch a 90-keyframe geometry flight.
        var tweaked = expanded
        tweaked.panelOpacity = 0.45
        stage.updateSilhouette(to: tweaked, animated: true)
        XCTAssertFalse(stage.isFlightActive)
    }

    @MainActor
    func testBundledAppIconAndRepoVersionResolveCleanly() {
        XCTAssertNotNil(
            Bundle.appModule.url(forResource: "OrimIslandLogo", withExtension: "png", subdirectory: "Resources"),
            "Settings and About views depend on OrimIslandLogo.png in Bundle.appModule"
        )
        let repoPlistURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/Info.plist")
        let plistVersion = (NSDictionary(contentsOf: repoPlistURL)?["CFBundleShortVersionString"] as? String) ?? ""
        XCTAssertFalse(plistVersion.isEmpty)
        XCTAssertEqual(AppVersion.current, plistVersion)
        let icon = SettingsWindowController.bundleAppIcon()
        XCTAssertEqual(icon.size, NSSize(width: 256, height: 256))
    }

    @MainActor
    func testMidCollapseWidthUpdatePreservesCollapseFlightBeginTime() {
        let host = NSView(frame: .zero)
        let stage = NotchSilhouetteStageView(hostingView: host)
        stage.animationSpeedProvider = { 1.0 }
        stage.reduceMotionProvider = { false }
        stage.frame = NSRect(x: 0, y: 0, width: 780, height: 800)
        stage.layoutSubtreeIfNeeded()

        let expanded = NotchSilhouetteTarget(
            totalWidth: 640,
            height: 220,
            shoulder: 16,
            bottomRadius: 24,
            offsetX: 0,
            expanded: true,
            usesVibrancy: true,
            strokeOpacity: 0.16,
            materialMode: .vibrancy,
            panelOpacity: 0.78
        )
        stage.updateSilhouette(to: expanded, animated: false)

        let collapsedInitial = NotchSilhouetteTarget(
            totalWidth: 320,
            height: 34,
            shoulder: 8,
            bottomRadius: 13,
            offsetX: 0,
            expanded: false,
            usesVibrancy: false,
            strokeOpacity: 0,
            materialMode: .vibrancy,
            panelOpacity: 0.78
        )
        stage.updateSilhouette(to: collapsedInitial, animated: true)
        let initialBeginTime = stage.currentFlightBeginTime
        XCTAssertNotNil(initialBeginTime)

        let collapsedSettled = NotchSilhouetteTarget(
            totalWidth: 296,
            height: 34,
            shoulder: 8,
            bottomRadius: 13,
            offsetX: 0,
            expanded: false,
            usesVibrancy: false,
            strokeOpacity: 0,
            materialMode: .vibrancy,
            panelOpacity: 0.78
        )
        stage.updateSilhouette(to: collapsedSettled, animated: true)
        XCTAssertEqual(stage.currentFlightBeginTime, initialBeginTime)
    }

    @MainActor
    func testHoverActionLabelsAndFixedHeight() {
        XCTAssertEqual(SessionCardHoverActionsView.fixedHeight, 18)

        let originalLanguage = L10n.shared.language
        defer { L10n.shared.language = originalLanguage }

        L10n.shared.language = "zh"
        let zhIdle = SessionCardHoverActionsView.actionLabels(isPinned: false, isArchived: false)
        XCTAssertEqual(zhIdle.archive, "归档隐藏")
        XCTAssertEqual(zhIdle.pin, "置顶")
        XCTAssertEqual(zhIdle.remove, "移除")

        let zhActive = SessionCardHoverActionsView.actionLabels(isPinned: true, isArchived: true)
        XCTAssertEqual(zhActive.archive, "取消归档")
        XCTAssertEqual(zhActive.pin, "取消置顶")

        L10n.shared.language = "en"
        let enIdle = SessionCardHoverActionsView.actionLabels(isPinned: false, isArchived: false)
        XCTAssertEqual(enIdle.archive, "Archive")
        XCTAssertEqual(enIdle.pin, "Pin")
        XCTAssertEqual(enIdle.remove, "Remove")
    }

    @MainActor
    func testPanelOpacityStepAndSliderRowSnappingEliminateDrift() {
        XCTAssertEqual(PanelOpacity.step, 0.01, accuracy: 0.0001)

        let range = PanelOpacity.minimum...PanelOpacity.maximum
        XCTAssertEqual(
            FlowSettingsSliderRow.snappedValue(0.7000000000000001, in: range, step: PanelOpacity.step),
            0.7,
            accuracy: 0.0000001
        )
        XCTAssertEqual(
            FlowSettingsSliderRow.snappedValue(0.784, in: range, step: PanelOpacity.step),
            0.78,
            accuracy: 0.0000001
        )
        XCTAssertEqual(
            FlowSettingsSliderRow.snappedValue(0.1, in: range, step: PanelOpacity.step),
            PanelOpacity.minimum,
            accuracy: 0.0000001
        )
        XCTAssertEqual(
            FlowSettingsSliderRow.snappedValue(1.5, in: range, step: PanelOpacity.step),
            PanelOpacity.maximum,
            accuracy: 0.0000001
        )
        XCTAssertEqual(
            FlowSettingsSliderRow.snappedValue(.nan, in: range, step: PanelOpacity.step),
            PanelOpacity.minimum,
            accuracy: 0.0000001
        )
    }

    @MainActor
    func testAutoHiddenCollapsedHitRectStaysStrictlyInsideNotchBounds() {
        let frame = NSRect(x: 400, y: 800, width: 800, height: 180)
        let hiddenRect = PanelWindowController.collapsedHitRect(
            panelFrame: frame,
            collapsedWidth: 180,
            fallbackWidth: 520,
            offsetX: 60,
            topBarHeight: 38,
            autoHiddenForIdle: true
        )
        XCTAssertEqual(hiddenRect.midX, frame.midX, accuracy: 0.001)
        XCTAssertEqual(hiddenRect.width, 188, accuracy: 0.001)
        XCTAssertEqual(hiddenRect.minY, frame.maxY - 42, accuracy: 0.001)
        XCTAssertFalse(hiddenRect.contains(NSPoint(x: frame.midX + 120, y: frame.maxY - 10)))
        XCTAssertTrue(hiddenRect.contains(NSPoint(x: frame.midX, y: frame.maxY - 10)))

        let visibleRect = PanelWindowController.collapsedHitRect(
            panelFrame: frame,
            collapsedWidth: 180,
            fallbackWidth: 520,
            offsetX: 60,
            topBarHeight: 38,
            autoHiddenForIdle: false
        )
        XCTAssertEqual(visibleRect.midX, frame.midX + 60, accuracy: 0.001)
        XCTAssertEqual(visibleRect.width, 194, accuracy: 0.001)
        XCTAssertEqual(visibleRect.minY, frame.maxY - 46, accuracy: 0.001)
    }

    @MainActor
    func testKeyboardSessionNavigationWrapsAndHandlesEmptyList() {
        let ids = ["s1", "s2", "s3"]
        XCTAssertNil(AppState.nextKeyboardSelectedSessionId(current: nil, visibleIds: [], delta: 1))
        XCTAssertEqual(AppState.nextKeyboardSelectedSessionId(current: nil, visibleIds: ids, delta: 1), "s1")
        XCTAssertEqual(AppState.nextKeyboardSelectedSessionId(current: nil, visibleIds: ids, delta: -1), "s3")
        XCTAssertEqual(AppState.nextKeyboardSelectedSessionId(current: "s1", visibleIds: ids, delta: 1), "s2")
        XCTAssertEqual(AppState.nextKeyboardSelectedSessionId(current: "s3", visibleIds: ids, delta: 1), "s1")
        XCTAssertEqual(AppState.nextKeyboardSelectedSessionId(current: "s1", visibleIds: ids, delta: -1), "s3")
        XCTAssertEqual(AppState.nextKeyboardSelectedSessionId(current: "missing", visibleIds: ids, delta: 1), "s1")
    }

    @MainActor
    func testMidExpandHeightUpdatePreservesExpandFlightBeginTimeAndElasticBounce() {
        let growing = NotchSilhouetteTiming.profile(for: .growing, speed: 1.0)
        XCTAssertEqual(growing.widthBounce, 0.16, accuracy: 0.0001)
        XCTAssertEqual(growing.heightBounce, 0.14, accuracy: 0.0001)

        let host = NSView(frame: .zero)
        let stage = NotchSilhouetteStageView(hostingView: host)
        stage.animationSpeedProvider = { 1.0 }
        stage.reduceMotionProvider = { false }
        stage.frame = NSRect(x: 0, y: 0, width: 780, height: 800)
        stage.layoutSubtreeIfNeeded()

        let collapsed = NotchSilhouetteTarget(
            totalWidth: 260,
            height: 34,
            shoulder: 8,
            bottomRadius: 13,
            offsetX: 0,
            expanded: false,
            usesVibrancy: false,
            strokeOpacity: 0,
            materialMode: .vibrancy,
            panelOpacity: 0.78
        )
        stage.updateSilhouette(to: collapsed, animated: false)

        let expandedEstimate = NotchSilhouetteTarget(
            totalWidth: 640,
            height: 220,
            shoulder: 16,
            bottomRadius: 24,
            offsetX: 0,
            expanded: true,
            usesVibrancy: true,
            strokeOpacity: 0.16,
            materialMode: .vibrancy,
            panelOpacity: 0.78
        )
        stage.updateSilhouette(to: expandedEstimate, animated: true)
        guard let initialBegin = stage.currentFlightBeginTime else {
            XCTFail("Expected active expand flight")
            return
        }

        usleep(15_000)

        let expandedMeasured = NotchSilhouetteTarget(
            totalWidth: 640,
            height: 360,
            shoulder: 16,
            bottomRadius: 24,
            offsetX: 0,
            expanded: true,
            usesVibrancy: true,
            strokeOpacity: 0.16,
            materialMode: .vibrancy,
            panelOpacity: 0.78
        )
        stage.updateSilhouette(to: expandedMeasured, animated: true)
        XCTAssertEqual(stage.currentFlightBeginTime ?? -1, initialBegin, accuracy: 0.0001)
    }

    @MainActor
    func testAnimatedFlightKeepsGlassBackdropSynchronizedThroughoutFlight() {
        let host = NSView(frame: .zero)
        let stage = NotchSilhouetteStageView(hostingView: host)
        stage.animationSpeedProvider = { 1.0 }
        stage.reduceMotionProvider = { false }
        stage.frame = NSRect(x: 0, y: 0, width: 780, height: 800)
        stage.layoutSubtreeIfNeeded()

        let collapsed = NotchSilhouetteTarget(
            totalWidth: 260,
            height: 34,
            shoulder: 8,
            bottomRadius: 13,
            offsetX: 0,
            expanded: false,
            usesVibrancy: false,
            strokeOpacity: 0.0,
            materialMode: .vibrancy,
            panelOpacity: 0.78
        )
        let expanded = NotchSilhouetteTarget(
            totalWidth: 640,
            height: 180,
            shoulder: 16,
            bottomRadius: 24,
            offsetX: 0,
            expanded: true,
            usesVibrancy: true,
            strokeOpacity: 0.16,
            materialMode: .vibrancy,
            panelOpacity: 0.78
        )

        // Expanding in vibrancy mode must keep live frosted glass visible at consistent
        // opacity from Frame 0 (no hidden-glass delay or post-expand opacity jump).
        stage.updateSilhouette(to: collapsed, animated: false)
        stage.updateSilhouette(to: expanded, animated: true)
        XCTAssertTrue(stage.isFlightActive)
        XCTAssertTrue(stage.isGlassSurfaceShowing)
        XCTAssertEqual(stage.backdropLayerOpacity, 0.0, accuracy: 0.001)

        // Collapsing in vibrancy mode must likewise keep glass synchronized with the morphing path.
        stage.updateSilhouette(to: expanded, animated: false)
        stage.updateSilhouette(to: collapsed, animated: true)
        XCTAssertTrue(stage.isFlightActive)
        XCTAssertTrue(stage.isGlassSurfaceShowing)
        XCTAssertEqual(stage.backdropLayerOpacity, 0.0, accuracy: 0.001)

        // Pure black mode keeps glass hidden and solid black backdrop active.
        var pureCollapsed = collapsed
        pureCollapsed.materialMode = .pureBlack
        var pureExpanded = expanded
        pureExpanded.materialMode = .pureBlack
        pureExpanded.usesVibrancy = false
        stage.updateSilhouette(to: pureCollapsed, animated: false)
        stage.updateSilhouette(to: pureExpanded, animated: true)
        XCTAssertFalse(stage.isGlassSurfaceShowing)
        XCTAssertEqual(stage.backdropLayerOpacity, 1.0, accuracy: 0.001)
    }

    @MainActor
    func testAutoHiddenPanelDoesNotRevealOnPrehoverOnly() {
        XCTAssertFalse(PanelWindowController.shouldRevealAutoHiddenPanel(isExpanded: false, hasPendingAutoHide: false))
        XCTAssertTrue(PanelWindowController.shouldRevealAutoHiddenPanel(isExpanded: true, hasPendingAutoHide: false))
        XCTAssertTrue(PanelWindowController.shouldRevealAutoHiddenPanel(isExpanded: false, hasPendingAutoHide: true))
    }
}
