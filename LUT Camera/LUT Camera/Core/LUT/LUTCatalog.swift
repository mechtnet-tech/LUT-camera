import Foundation

struct LUTCatalogItem: Identifiable, Hashable {
    let id = UUID()
    let filename: String
    let displayName: String
}

enum LUTCatalog {
    static let defaultItems: [LUTCatalogItem] = [
        .init(filename: "Agfa Vista.png", displayName: "Agfa Vista"),
        .init(filename: "Agfa Vista_1.png", displayName: "Agfa Vista 1"),
        .init(filename: "Kodak Gold.png", displayName: "Kodak Gold"),
        .init(filename: "Fuji Velvia.png", displayName: "Fuji Velvia"),
        .init(filename: "B-W_2.png", displayName: "B-W 2"),
        .init(filename: "B-W_3.png", displayName: "B-W 3"),
        .init(filename: "7_LUT_BW_2.png", displayName: "7 LUT BW 2")
    ]
}
