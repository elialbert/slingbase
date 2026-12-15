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
            let primary = try #require(PullZone.primary(of: id))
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

    @Test func shownSetFollowsSelectionAimingAndToggle() {
        let world = D.makeWorld()
        #expect(PullZone.shown(selected: nil, aimingShip: nil, showAll: false, in: world).isEmpty)
        #expect(PullZone.shown(selected: D.shipInner, aimingShip: nil, showAll: false, in: world).isEmpty)
        #expect(PullZone.shown(selected: D.dune, aimingShip: nil, showAll: false, in: world) == [D.dune])
        let all = PullZone.shown(selected: nil, aimingShip: nil, showAll: true, in: world)
        #expect(Set(all) == Set(DemoSystemTests.planets.filter { D.look($0)?.role == .planet }))
        #expect(all == all.sorted())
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
