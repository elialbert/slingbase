import CoreGraphics
import Testing
@testable import Slingbase

struct TapTargetTests {
    @Test func everyTimeControlHitFrameIsAtLeast44() {
        let frames = TapTarget.timeControlFrames()
        #expect(frames.count == TapTarget.timeControlCount)
        for f in frames {
            #expect(f.width >= 44 && f.height >= 44)
        }
    }

    @Test func hitFramesDoNotOverlap() {
        let frames = TapTarget.timeControlFrames()
        for i in frames.indices {
            for j in frames.indices where j > i {
                #expect(!frames[i].intersects(frames[j]))
            }
        }
        // Speed −/+ also clear the readout between them.
        #expect(frames[4].minY - frames[3].maxY >= TapTarget.speedLabelHeight)
    }

    @Test func minimumIsTheHIGValue() {
        #expect(TapTarget.minHit >= 44)
    }
}
