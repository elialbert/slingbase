import Foundation
import SlingCore
import Testing
@testable import Slingbase

/// Pull zones (0012): Hill radii from live state, and the circles drawn.
@MainActor
struct PullZoneTests {
    typealias D = DemoSystem

    /// At t = 0 every planet but the eccentric ones is on a circular orbit, so
    /// the live radius equals the 0009 table's (periapsis) value to rounding;
    /// for eccentric ones r ≥ q, and r ≤ a(1+e) bounds it from above.
    @Test func hillRadiiMatchTheTable() throws {
        let world = D.makeWorld()
        for id in DemoSystemTests.planets {
            let table = DemoSystemTests.hillRadius(id, in: world)
            let live = try #require(PullZone.hillRadius(of: id, in: world))
            let primary = id == D.atlasMoon ? D.atlas : D.star   // independent of the helper
            let el = try #require(world.orbitalElements(of: id, relativeTo: primary))
            if el.eccentricity < 1e-3 {
                #expect(abs(live - table) <= 1e-3 * table, "\(id): \(live) vs \(table)")
            }
            // Never below the periapsis value (1e-9 slack for rounding), and
            // never above the apoapsis one.
            #expect(live >= table * (1 - 1e-9) || primary != D.star)
            #expect(live <= table * (1 + el.eccentricity) / (1 - el.eccentricity) * (1 + 1e-9) || primary != D.star)
        }
    }

    @Test func formulaAndMissingZones() {
        #expect(abs(PullZone.hillRadius(distance: 100, mass: 3, primaryMass: 9) - 100 * cbrt(1.0 / 9)) < 1e-12)
        #expect(PullZone.hillRadius(distance: 100, mass: 0, primaryMass: 9) == 0)
        let world = D.makeWorld()
        #expect(PullZone.hillRadius(of: D.star, in: world) == nil)
        #expect(PullZone.hillRadius(of: D.shipInner, in: world) == nil)
        // The moon's is relative to Atlas, so much smaller than a planet's.
        let moon = PullZone.hillRadius(of: D.atlasMoon, in: world)
        let atlas = PullZone.hillRadius(of: D.atlas, in: world)
        #expect((moon ?? .infinity) < (atlas ?? 0))
    }

    @Test func fadeRisesWithScreenRadius() {
        #expect(PullZone.fade(screenRadius: 2) == 0)
        #expect(PullZone.fade(screenRadius: 100) == 1)
        #expect(PullZone.fade(screenRadius: 18) > 0 && PullZone.fade(screenRadius: 18) < 1)
    }

    /// The moon's primary is Atlas, not the star: its radius is its distance
    /// to Atlas times (m_moon / 3 m_Atlas)^(1/3), computed here by hand.
    @Test func moonUsesAtlasAsPrimary() throws {
        let world = D.makeWorld()
        let moon = try #require(world.body(D.atlasMoon)), atlas = try #require(world.body(D.atlas))
        let expected = (moon.position - atlas.position).length * cbrt(moon.mass / (3 * atlas.mass))
        let live = try #require(PullZone.hillRadius(of: D.atlasMoon, in: world))
        #expect(abs(live - expected) < 1e-12)
        let wrong = (moon.position - world.body(D.star)!.position).length * cbrt(moon.mass / (3 * world.body(D.star)!.mass))
        #expect(live < wrong / 5)
    }

    static func shown(_ w: World, _ sel: BodyID? = nil, aiming: BodyID? = nil, all: Bool = false) -> [BodyID] {
        var out: [BodyID] = []
        PullZone.shown(selected: sel, aimingShip: aiming, showAll: all, in: w, into: &out)
        return out
    }

    @Test func shownSetFollowsSelectionAimingAndToggle() throws {
        let world = D.makeWorld()
        #expect(Self.shown(world).isEmpty)
        #expect(Self.shown(world, D.shipInner).isEmpty)
        #expect(Self.shown(world, D.dune) == [D.dune])
        // Show-all: every planet and the moon.
        let all = Self.shown(world, all: true)
        #expect(Set(all) == Set(DemoSystemTests.planets + [D.atlasMoon]))
        #expect(all.contains(D.atlasMoon))
        #expect(all == all.sorted())
        // Aiming: a ship far from every zone shows none; one placed next to
        // Dune (inside 2 Hill radii) shows Dune's, and only the near ones.
        #expect(Self.shown(world, aiming: D.shipInner).isEmpty)
        let dune = try #require(world.body(D.dune))
        let h = try #require(PullZone.hillRadius(of: D.dune, in: world))
        func moved(shipAt p: Vec2) throws -> World {
            var bodies = world.bodies.filter { $0.id != D.shipInner }
            bodies.append(.ship(id: D.shipInner, position: p))
            return try World(config: D.config, bodies: bodies)
        }
        let near = try moved(shipAt: dune.position + Vec2(1.5 * h, 0))
        #expect(Self.shown(near, aiming: D.shipInner) == [D.dune])
        let far = try moved(shipAt: dune.position + Vec2(2.5 * h, 0))
        #expect(!Self.shown(far, aiming: D.shipInner).contains(D.dune))
    }

    /// A planet's frame: its circle stays centred on the screen centre (the
    /// planet's position) with the live Hill radius times the zoom, every frame.
    @Test func circleTracksItsBodyInAPlanetFrame() throws {
        let scene = SystemSceneTests.makeScene()
        scene.update(10)
        scene.switchFrame(to: D.atlas, animated: false)
        scene.setCameraForTesting(Camera(center: .zero, scale: 4))
        scene.select(D.atlas)
        let moon = try #require(scene.time.clock.world.index(of: D.atlasMoon))
        var t = 10.0
        for _ in 0..<120 {
            t += 1.0 / 60
            scene.update(t)
            let zones = scene.pullZonesForTesting
            let z = try #require(zones.first)
            let world = scene.time.clock.world
            #expect(z.center == .zero)
            let h = try #require(PullZone.hillRadius(of: D.atlas, in: world))
            #expect(abs(z.radius - h * scene.viewCamera.scale) < 0.5)
            #expect(z.alpha > 0)
        }
        // Selecting the moon puts its circle on the moon, which moves on screen.
        // (zoomed in: at the planet's zoom the moon's small zone is faded out)
        scene.setCameraForTesting(Camera(center: .zero, scale: 40))
        scene.select(D.atlasMoon)
        scene.update(t + 1.0 / 60)
        let z = try #require(scene.pullZonesForTesting.first)
        #expect((z.center - scene.screenPositionsForTesting[moon]).length < 1e-3)  // SKNode positions are Float32
    }

    @Test func zoomedOutHidesTheCircle() {
        let scene = SystemSceneTests.makeScene()
        scene.select(D.dune)
        scene.setCameraForTesting(Camera(center: .zero, scale: 1e-4))
        scene.update(1)
        #expect(scene.pullZonesForTesting.isEmpty)
    }
}
