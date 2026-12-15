import Foundation
import SlingCore
import Testing
@testable import Slingbase

/// Closest-approach readout (ticket 0015): the refined distance against a
/// brute-force scan, which body is labelled, no marks for bodies the path
/// doesn't approach, the Hill-radius zones, and ticks landing on the drawn
/// path in a moving frame.
@MainActor
struct ClosestApproachTests {
    static let ship = BodyID(9)
    static let near = BodyID(1), far = BodyID(2), second = BodyID(3)

    /// Pinned bodies with unit radius, and a ship that starts at x = 40
    /// heading in −x at `offset` above the x axis.
    static func world(offset: Double, extra: [Body] = []) throws -> World {
        try World(bodies: [
            .massive(id: near, position: .zero, mass: 50, radius: 1, pinned: true),
            .massive(id: far, position: Vec2(0, 600), mass: 50, radius: 1, pinned: true),
            .ship(id: ship, position: Vec2(40, offset), velocity: Vec2(-7.3, 0)),
        ] + extra)
    }

    static func result(_ world: World, steps: Int = 1_200, sampleEvery: Int = 6) throws -> PreviewResult {
        try PreviewResult.compute(PreviewRequest(
            world: world, keptInputs: [], candidate: Impulse(shipID: ship, deltaV: .zero, atStep: 0),
            revision: 0, horizonSteps: steps, sampleEvery: sampleEvery))
    }

    /// Minimum centre distance to `body`, from a scan of every single step.
    static func bruteForceMinimum(_ world: World, body: BodyID, steps: Int = 1_200) throws -> Double {
        let p = try World.predict(from: world, steps: steps, sampleEvery: 1, tracking: [ship, body])
        let s = try #require(p.track(ship)), b = try #require(p.track(body))
        return zip(s.positions, b.positions).map { ($0 - $1).length }.min() ?? .infinity
    }

    @Test(arguments: [2.5, 4.0, 7.0])
    func reportedDistanceMatchesBruteForceScan(offset: Double) throws {
        let w = try Self.world(offset: offset)
        let r = try Self.result(w)
        let a = try #require(r.approaches.first { $0.body == Self.near })
        let truth = try Self.bruteForceMinimum(w, body: Self.near)
        // The refinement interpolates between samples 6 steps apart; against
        // a scan of every step it agrees to well under 1 % (the chord sags
        // inside a curved path by ~ s²κ/8 ≈ 0.15 % here).
        #expect(abs(a.distance - truth) / truth < 0.005)
        // And it is a refinement: no sample is closer than the report.
        let nearest = zip(r.positions, r.steps).map { p, _ in (p - .zero).length }.min() ?? .infinity
        #expect(a.distance <= nearest + 1e-12)
        // Between samples, not on one (else the test pins no refinement).
        #expect(a.fraction > 0 && a.fraction < 1)
        // Its recorded position is on the sampled path.
        let k = a.index
        #expect((r.positions[k] + (r.positions[k + 1] - r.positions[k]) * a.fraction - a.position).length < 1e-12)
    }

    @Test func noMarkForBodiesThePathDoesNotApproach() throws {
        // The flyby passes `near` only; `far` is 600 units off.
        let r = try Self.result(try Self.world(offset: 4))
        #expect(r.approaches.map(\.body) == [Self.near])
        // A path that stays outside the zone (10 radii) of both has none.
        let wide = try Self.result(try Self.world(offset: 25))
        #expect(wide.approaches.isEmpty)
        // A path still closing in at the horizon has no periapsis yet.
        let short = try Self.result(try Self.world(offset: 4), steps: 200)
        #expect(short.approaches.isEmpty)
    }

    @Test func labelPicksTheTargetedOrEarliestBodyAheadOfTheShip() throws {
        // A second body sits 2.5 units off the ship's own path, well after
        // the first flyby (placed from the one-body run's sample at step 1800).
        let solo = try Self.result(try Self.world(offset: 4), steps: 2_400)
        let k = try #require(solo.steps.firstIndex(of: 1_800))
        let two = try Self.world(offset: 4, extra: [
            .massive(id: Self.second, position: solo.positions[k] + Vec2(0, 2.5), mass: 1, radius: 1, pinned: true)])
        let r = try Self.result(two, steps: 2_400)
        #expect(r.approaches.map(\.body) == [Self.near, Self.second])
        let first = r.approaches[0], later = r.approaches[1]
        #expect(first.step < later.step)
        #expect(ClosestApproach.labelled(r.approaches, after: 0, target: nil) == first)
        #expect(ClosestApproach.labelled(r.approaches, after: 0, target: Self.second) == later)
        // A target the path doesn't approach falls back to the earliest.
        #expect(ClosestApproach.labelled(r.approaches, after: 0, target: Self.far) == first)
        // Once the ship is past the first, the label moves to the next.
        #expect(ClosestApproach.labelled(r.approaches, after: Int(first.step) + 1, target: nil) == later)
        #expect(ClosestApproach.labelled(r.approaches, after: Int(later.step) + 1, target: nil) == nil)
    }

    @Test func labelTextReadsDistanceInRadii() {
        #expect(ApproachMarks.text(name: "Tide", distance: 2.3, radius: 1) == "Tide · 2.3 radii")
        #expect(ApproachMarks.text(name: "Atlas", distance: 3.4, radius: 1.7) == "Atlas · 2.0 radii")
        #expect(ApproachMarks.text(name: "Rime", distance: 24.9, radius: 2) == "Rime · 12 radii")
    }

    @Test func zonesUseTheHillRadiusOrTenRadii() throws {
        let w = DemoSystem.makeWorld()
        func hill(_ id: BodyID) -> Double? { w.index(of: id).flatMap { ClosestApproach.hillRadius(ofBodyAt: $0, in: w) } }
        func zone(_ id: BodyID) throws -> Double { ClosestApproach.zoneRadius(ofBodyAt: try #require(w.index(of: id)), in: w) }
        // The DemoSystem table (r_H = q (m/3M)^(1/3)); 2 % for its rounding.
        #expect(abs(try #require(hill(DemoSystem.tide)) - 6.1) < 0.12)
        #expect(abs(try #require(hill(DemoSystem.atlas)) - 32.4) < 0.65)
        #expect(abs(try #require(hill(DemoSystem.rime)) - 47.6) < 0.95)
        #expect(hill(DemoSystem.star) == nil)
        // Tide's Hill radius (6.1) is under 10 of its radii (10): the larger wins.
        #expect(try zone(DemoSystem.tide) == 10 * DemoSystem.tideRadius)
        #expect(abs(try zone(DemoSystem.atlas) - (hill(DemoSystem.atlas) ?? 0)) < 1e-12)
        #expect(try zone(DemoSystem.star) == 10 * DemoSystem.starRadius)
    }

    @Test func hillRadiusFollowsTheCurrentSeparationNotThePeriapsis() throws {
        // A body on an eccentric orbit, away from periapsis: r_H uses the
        // current distance r (0012), so it is 2× at 2× the distance.
        func hill(at x: Double) throws -> Double {
            let w = try World(bodies: [
                .massive(id: BodyID(1), position: .zero, mass: 3_000, radius: 5, pinned: true),
                .massive(id: BodyID(2), position: Vec2(x, 0), velocity: Vec2(0, 1), mass: 1, radius: 0.1)])
            return try #require(ClosestApproach.hillRadius(ofBodyAt: 1, in: w))
        }
        let expected = 10 * Foundation.cbrt(1.0 / 9_000)   // r (m/3M)^(1/3) at r = 10
        #expect(abs(try hill(at: 10) - expected) < 1e-12)
        #expect(abs(try hill(at: 25) - 2.5 * expected) < 1e-12)
    }

    @Test func minimaInsideASegmentAreFound() {
        let zero = [Vec2](repeating: .zero, count: 3)
        func find(_ ship: [Vec2]) -> [Approach] {
            ClosestApproach.find(steps: [0, 6, 12], ship: ship, subjects: [.init(id: Self.near, zone: 10, positions: zero)])
        }
        // Passes over the body inside the first segment, never sampled near it.
        let pass = find([Vec2(-2, 1), Vec2(2, 1), Vec2(3, 1)])
        #expect(pass.count == 1)
        #expect(pass.first.map { abs($0.distance - 1) < 1e-12 && $0.index == 0 && abs($0.fraction - 0.5) < 1e-12 } == true)
        // Goes in and back out: two minima, one in each segment.
        let there = find([Vec2(-2, 1), Vec2(1, 1), Vec2(-2, 1)])
        #expect(there.map(\.index) == [0, 1])
        #expect(there.allSatisfy { abs($0.distance - 1) < 1e-12 })
        // A minimum on a sample is reported once, not by both its segments.
        let onSample = find([Vec2(-2, 1), Vec2(0, 1), Vec2(2, 1)])
        #expect(onSample.count == 1 && onSample[0].distance == 1)
        // Still closing in at the last sample, or already receding at the first: none.
        #expect(find([Vec2(5, 0), Vec2(3, 0), Vec2(1, 0)]).isEmpty)
        #expect(find([Vec2(1, 0), Vec2(3, 0), Vec2(5, 0)]).isEmpty)
        // A flat stretch (a ship sitting still) is not an approach.
        #expect(find([Vec2(2, 0), Vec2(2, 0), Vec2(2, 0)]).isEmpty)
    }

    @Test func readoutNamesTheLabelledEncounterEvenWhenFadedByZoom() throws {
        let r = try Self.result(try Self.world(offset: 4))
        let a = try #require(r.approaches.first)
        let expected = "Closest approach: Rock, " + String(format: "%.1f", a.distance) + " radii"
        #expect(Self.draw(r).readout == expected)
        #expect(Self.draw(r, scale: 0.5).readout == expected)   // label faded, readout kept
        #expect(Self.draw(r, opacity: 0).readout == nil)
    }

    @Test func recomputingGivesTheSameApproaches() throws {
        let w = try Self.world(offset: 4)
        #expect(try Self.result(w).approaches == Self.result(w).approaches)
    }

    // MARK: Drawing

    /// A frame whose origin slides along +x as the steps go by (0006's case).
    static func origin(_ step: Int) -> Vec2 { Vec2(Double(step) * 0.05, 0) }
    static let cam = Camera(center: .zero, scale: 5)
    static func project(_ p: Vec2, _ step: Int) -> Vec2? { cam.worldToScreen(p - origin(step)) }

    static func draw(_ r: PreviewResult, scale: Double = 5, opacity: Double = 1, target: BodyID? = nil,
                     into marks: ApproachMarks = ApproachMarks()) -> ApproachMarks {
        marks.update(result: r, currentStep: 0, opacity: opacity, target: target,
                     viewSize: CGSize(width: 4000, height: 4000), pointsPerUnit: scale,
                     name: { $0 == near ? "Rock" : nil }, zone: { _ in 10 }, radius: { _ in 1 },
                     project: Self.project)
        return marks
    }

    @Test func tickLandsOnTheDrawnPathInAMovingFrame() throws {
        let r = try Self.result(try Self.world(offset: 4))
        let a = try #require(r.approaches.first)
        let marks = Self.draw(r)
        let drawn = try #require(marks.tickPositions.first)
        #expect(marks.tickPositions.count == 1)
        let p0 = try #require(Self.project(r.positions[a.index], r.steps[a.index]))
        let p1 = try #require(Self.project(r.positions[a.index + 1], r.steps[a.index + 1]))
        // On the segment between the two drawn vertices, at its fraction.
        #expect((drawn - (p0 + (p1 - p0) * a.fraction)).length < 1e-9)
    }

    @Test func labelShowsAndFadesWithZoom() throws {
        let r = try Self.result(try Self.world(offset: 4))
        let a = try #require(r.approaches.first)
        let marks = Self.draw(r)
        #expect(marks.shownLabel == ApproachMarks.text(name: "Rock", distance: a.distance, radius: 1))
        #expect(marks.labelAlphaShown > 0.5)
        // Zoomed far out the zone is a few points across: no label, tick stays.
        let small = Self.draw(r, scale: 0.5)
        #expect(small.shownLabel == nil)
        #expect(small.tickPositions.count == 1)
        // Faded out with the path (afterglow): nothing drawn.
        #expect(Self.draw(r, opacity: 0).tickPositions.isEmpty)
        // A body with no name gets a tick but no label.
        let unnamed = ApproachMarks()
        unnamed.update(result: r, currentStep: 0, opacity: 1, target: nil, viewSize: CGSize(width: 4000, height: 4000),
                       pointsPerUnit: 5, name: { _ in nil }, zone: { _ in 10 }, project: Self.project)
        #expect(unnamed.shownLabel == nil && unnamed.tickPositions.count == 1)
    }

    @Test func ticksBehindTheShipAreNotDrawn() throws {
        let r = try Self.result(try Self.world(offset: 4))
        let a = try #require(r.approaches.first)
        let marks = ApproachMarks()
        marks.update(result: r, currentStep: Int(a.step) + 1, opacity: 1, target: nil,
                     viewSize: CGSize(width: 4000, height: 4000), pointsPerUnit: 5,
                     name: { _ in "Rock" }, zone: { _ in 10 }, project: Self.project)
        #expect(marks.tickPositions.isEmpty)
    }
}
