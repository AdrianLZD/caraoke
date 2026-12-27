import Foundation
import Network

/// Indica si el iPhone sale a internet por Wi-Fi.
enum Connection {
    private static let monitor: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.start(queue: DispatchQueue(label: "letrascar.connection"))
        return monitor
    }()

    /// Se llama al abrir la app para que el dato esté listo en la primera canción.
    static func start() { _ = monitor }

    /// La primera interfaz es la preferida: así no debería contar el Wi-Fi sin internet de CarPlay.
    /// Un punto de acceso personal o el modo de datos reducidos cuentan como datos.
    static var isWiFi: Bool {
        let path = monitor.currentPath
        return path.status == .satisfied && path.availableInterfaces.first?.type == .wifi
            && !path.isExpensive && !path.isConstrained
    }
}
