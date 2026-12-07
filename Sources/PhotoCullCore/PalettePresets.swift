/// A named built-in palette: dark to light, equal weights.
public struct PalettePreset: Sendable, Identifiable {
    public let name: String
    public let swatches: [PaletteSwatch]
    public var id: String { name }

    init(_ name: String, _ hexes: [String]) {
        self.name = name
        swatches = hexes.map { PaletteSwatch(hex: $0, weight: 1 / Double(hexes.count))! }
    }
}

/// photoCull's 36 built-in palettes.
public enum PalettePresets {
    public static let all: [PalettePreset] = [
        PalettePreset("Golden Hour", ["#3B2414", "#8A4B1F", "#D9822B", "#F2B65A", "#FCE6B8"]),
        PalettePreset("Teal & Orange", ["#0F2A33", "#1F5C66", "#4F9A9A", "#E08A4B", "#F6D2AE"]),
        PalettePreset("Nordic Frost", ["#1C2633", "#3E5468", "#7D97AD", "#BCD0DE", "#EEF3F7"]),
        PalettePreset("Kodak Warm", ["#2A1E17", "#6B4A32", "#B88552", "#E3BD86", "#F7E7C9"]),
        PalettePreset("Fuji Green", ["#17211B", "#355040", "#6E8B6A", "#B7C49A", "#ECEBD2"]),
        PalettePreset("Matte Fade", ["#3A3836", "#625E59", "#8F8A82", "#BDB6AA", "#E2DCD0"]),
        PalettePreset("Neon Night", ["#0D0B1E", "#3A1458", "#B4237D", "#2CC8D6", "#F3E9FF"]),
        PalettePreset("Desert Dust", ["#3A2A20", "#7A5640", "#B98A63", "#DDB894", "#F4E3CC"]),
        PalettePreset("Deep Forest", ["#0E1A12", "#1F3B27", "#3F6B45", "#86A274", "#D3DDB8"]),
        PalettePreset("Coastal Blue", ["#0B2238", "#1D4E79", "#3F86B8", "#9CC8E2", "#EAF4F8"]),
        PalettePreset("Autumn Leaves", ["#2B1409", "#6E2A10", "#B5521E", "#D99A3E", "#F0D9A8"]),
        PalettePreset("Cherry Blossom", ["#3A2430", "#7D4A5E", "#C78DA0", "#EDC3CF", "#FBEFF2"]),
        PalettePreset("Bleach Bypass", ["#1E1F1F", "#4A4D4C", "#7E8381", "#B4B8B4", "#E4E6E1"]),
        PalettePreset("Cinema Noir", ["#0A0A0B", "#2A2B2E", "#56585C", "#9A9C9F", "#E8E8E6"]),
        PalettePreset("Pastel Dream", ["#6B6F8E", "#A9B4D6", "#F2C6C2", "#F8E3B6", "#FBF7EE"]),
        PalettePreset("Moody Moss", ["#151A14", "#2F3A2A", "#56664A", "#8E9A73", "#C9CCB0"]),
        PalettePreset("Sunset Pop", ["#2A0F2E", "#7A1E48", "#E2484A", "#F59A3C", "#FDE3A0"]),
        PalettePreset("Arctic Mint", ["#10292B", "#25605F", "#55A39A", "#A8DCCF", "#EEFAF6"]),
        PalettePreset("Terracotta", ["#2E1810", "#6E3420", "#B65E3C", "#DE9B76", "#F5DCC8"]),
        PalettePreset("Lavender Fields", ["#231E3A", "#4D4276", "#8A7CB8", "#C6BDE3", "#F1EEF9"]),
        PalettePreset("Vintage Postcard", ["#2F2A24", "#6A5F4B", "#A99A6E", "#D8C897", "#F5ECCF"]),
        PalettePreset("Cross Process", ["#13261F", "#2E5B3C", "#9DB24A", "#E9D66B", "#FAF4D0"]),
        PalettePreset("Rose Gold", ["#3A2324", "#7A4C49", "#C08C80", "#E7C1B2", "#FAEAE2"]),
        PalettePreset("Midnight Blue", ["#060B1A", "#13224A", "#2C4B8A", "#6E8FC4", "#CFDCF0"]),
        PalettePreset("Tropical", ["#0C2A24", "#13705C", "#2FB38C", "#F2C14E", "#F7EBD0"]),
        PalettePreset("Sepia", ["#22170F", "#4F3824", "#8A6646", "#C2A07A", "#EDDCC2"]),
        PalettePreset("Cyberpunk", ["#0B0620", "#2D0F5A", "#E02F8C", "#F7D23E", "#3AE0F2"]),
        PalettePreset("Olive Grove", ["#1C1C10", "#44442A", "#76764A", "#AFA977", "#E2DDB9"]),
        PalettePreset("Ice Cream", ["#5E4B56", "#E59AA8", "#F5C9A0", "#BDE3D2", "#FFF6EA"]),
        PalettePreset("Wine Country", ["#1E0C12", "#4E1B2B", "#8A3446", "#C27C74", "#EDD3C4"]),
        PalettePreset("Overcast", ["#262A2E", "#4C5359", "#7A838A", "#AAB2B7", "#D9DEE0"]),
        PalettePreset("Polaroid", ["#2B2A35", "#5D5A6B", "#A89A8C", "#E3CFA8", "#F6F0E1"]),
        PalettePreset("Jungle", ["#08160E", "#16361E", "#2E6A33", "#6FAE45", "#D5E99B"]),
        PalettePreset("Copper Dusk", ["#1A1014", "#4B2524", "#94502F", "#D18C4F", "#F2D3A4"]),
        PalettePreset("Glacier", ["#0E1E2A", "#24485C", "#4F8CA6", "#A6D3E3", "#F2FBFE"]),
        PalettePreset("Monochrome Warm", ["#1A1714", "#433C35", "#756A5F", "#ADA294", "#E6DED2"]),
    ]
}
