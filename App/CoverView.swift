import SwiftUI

/// Portada de Spotify con caché en disco, para verla también sin conexión.
struct CoverView: View {
    let url: String?
    var symbol = "music.note"
    var size: CGFloat = 44
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.gray.opacity(0.25)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: symbol).font(.system(size: size * 0.4)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
        .task(id: url) { image = await Covers.load(url) }
    }
}

private enum Covers {
    private static let memory = NSCache<NSString, UIImage>()
    private static let session: URLSession = {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Portadas", isDirectory: true)
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 100_000_000, directory: folder)
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: configuration)
    }()

    static func load(_ address: String?) async -> UIImage? {
        guard let address, let url = URL(string: address) else { return nil }
        if let image = memory.object(forKey: address as NSString) { return image }
        guard let (data, _) = try? await session.data(from: url), let image = UIImage(data: data) else { return nil }
        memory.setObject(image, forKey: address as NSString)
        return image
    }
}
