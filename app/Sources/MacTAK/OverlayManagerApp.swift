// OverlayManagerApp.swift — the app's side of the Overlay Manager
// (OverlayManagerHost): the engine's view and goTo, the point and route
// editors, and the Data Packages dialogs.

import MacTAKComms
import MacTAKCore
import MacTAKCot

typealias OverlayModel = OverlayManagerModel<OverlayManagerApp>

@MainActor
final class OverlayManagerApp: OverlayManagerHost {
    let engine: EngineHost
    let pointActions: PointActions
    let routeActions: RouteActions
    /// Set after launch when the app has a Data Packages list.
    var dataPackagesUI: DataPackagesUI?

    init(engine: EngineHost, pointActions: PointActions, routeActions: RouteActions) {
        self.engine = engine
        self.pointActions = pointActions
        self.routeActions = routeActions
    }

    var fieldOfView: FieldOfView? { engine.viewState.map(Self.fieldOfView) }

    var viewCenter: CotPoint? {
        guard let c = engine.viewState?.center, c.lat.isFinite, c.lon.isFinite else { return nil }
        return CotPoint(lat: c.lat, lon: c.lon)
    }

    func goTo(_ points: [CotPoint], altitude: Double?, marker: Bool, point: Bool) {
        engine.goTo(points, altitude: altitude, marker: marker, point: point)
    }

    func showPointDetails(_ id: String) { pointActions.details(id) }
    func sendRoute(_ id: String) { routeActions.sending = RouteActions.Target(id: id) }
    func deleteRoute(_ id: String) { routeActions.deleting = RouteActions.Target(id: id) }

    var hasDataPackagesUI: Bool { dataPackagesUI != nil }
    func promptExtract(_ node: OverlayTree.Node) { dataPackagesUI?.promptExtract(node) }
    func goToPackageFile(_ node: OverlayTree.Node) { dataPackagesUI?.goToFile(node) }
    func deleteCheckedPackages(_ nodes: [OverlayTree.Node]) { dataPackagesUI?.deletingCheckedPackages = nodes }
    func exportPackage(_ export: DataPackageExport) { dataPackagesUI?.export(export, includeAttachments: false) }

    static func fieldOfView(_ v: EngineBridge.ViewState) -> FieldOfView {
        func p(_ c: (lat: Double, lon: Double)) -> CotPoint { CotPoint(lat: c.lat, lon: c.lon) }
        return FieldOfView(upperLeft: p(v.upperLeft), upperRight: p(v.upperRight), lowerRight: p(v.lowerRight),
                           lowerLeft: p(v.lowerLeft), center: p(v.center), continuousScroll: v.continuousScroll)
    }
}