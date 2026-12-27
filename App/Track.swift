import Foundation

struct Track: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let duration: Double
    let coverURL: String?
}
