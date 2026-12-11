import Foundation

nonisolated struct VoterMapGeometry: Decodable, Equatable {
    nonisolated struct Canvas: Decodable, Equatable {
        let width: Double
        let height: Double

        enum CodingKeys: String, CodingKey {
            case width
            case height
        }

        nonisolated init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            width = try container.decode(Double.self, forKey: .width)
            height = try container.decode(Double.self, forKey: .height)
        }
    }

    let version: Int
    let canvas: Canvas
    let features: [VoterMapFeature]

    enum CodingKeys: String, CodingKey {
        case version
        case canvas
        case features
    }

    nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        canvas = try container.decode(Canvas.self, forKey: .canvas)
        features = try container.decode([VoterMapFeature].self, forKey: .features)
    }
}

nonisolated struct VoterMapFeature: Decodable, Equatable, Identifiable {
    let id: String
    let label: String
    let polygons: [VoterMapPolygon]
    let bbox: VoterMapBoundingBox

    enum CodingKeys: String, CodingKey {
        case id
        case label
        case polygons
        case bbox
    }

    nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decode(String.self, forKey: .label)
        polygons = try container.decode([VoterMapPolygon].self, forKey: .polygons)
        bbox = try container.decode(VoterMapBoundingBox.self, forKey: .bbox)
    }
}

nonisolated struct VoterMapPolygon: Decodable, Equatable {
    let rings: [[VoterMapPoint]]

    enum CodingKeys: String, CodingKey {
        case rings
    }

    nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rings = try container.decode([[VoterMapPoint]].self, forKey: .rings)
    }
}

nonisolated struct VoterMapBoundingBox: Decodable, Equatable {
    let minX: Double
    let minY: Double
    let maxX: Double
    let maxY: Double

    enum CodingKeys: String, CodingKey {
        case minX
        case minY
        case maxX
        case maxY
    }

    init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        minX = try container.decode(Double.self, forKey: .minX)
        minY = try container.decode(Double.self, forKey: .minY)
        maxX = try container.decode(Double.self, forKey: .maxX)
        maxY = try container.decode(Double.self, forKey: .maxY)
    }

    func contains(_ point: VoterMapPoint) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }

    var width: Double {
        maxX - minX
    }

    var height: Double {
        maxY - minY
    }
}

nonisolated struct VoterMapPoint: Decodable, Equatable {
    let x: Double
    let y: Double

    init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    nonisolated init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        x = try container.decode(Double.self)
        y = try container.decode(Double.self)
    }
}

extension VoterMapGeometry {
    nonisolated var featureBounds: VoterMapBoundingBox {
        guard let first = features.first?.bbox else {
            return VoterMapBoundingBox(minX: 0, minY: 0, maxX: canvas.width, maxY: canvas.height)
        }

        return features.dropFirst().reduce(first) { partial, feature in
            VoterMapBoundingBox(
                minX: min(partial.minX, feature.bbox.minX),
                minY: min(partial.minY, feature.bbox.minY),
                maxX: max(partial.maxX, feature.bbox.maxX),
                maxY: max(partial.maxY, feature.bbox.maxY)
            )
        }
    }
}

actor VoterMapGeometryLoader {
    enum LoadError: LocalizedError {
        case invalidStateCode
        case missingResource(String)
        case invalidPayload(String)

        var errorDescription: String? {
            switch self {
            case .invalidStateCode:
                return "Invalid state code."
            case .missingResource(let resource):
                return "Map resource not found: \(resource)"
            case .invalidPayload(let resource):
                return "Map resource is invalid: \(resource)"
            }
        }
    }

    static let shared = VoterMapGeometryLoader()

    /// The Congresses that have district maps of their own, as `VoterMapDistricts_<ST>_<congress>.json`, for
    /// the states that drew new lines for them (REL-46, approved 2026-11-23). The base files (`VoterMapDistricts_<ST>.json`)
    /// hold the 119th Congress's districts, which every other state keeps. A Congress's maps need its number
    /// here as well as their files.
    static let redrawnDistrictCongresses = [120]

    static let districtSubdirectories: [String?] = ["VoterMap/Districts", "Resources/VoterMap/Districts", "Districts", nil]

    /// Decoded files, by resource.
    private var cache: [String: VoterMapGeometry] = [:]
    /// The district map chosen for a state and a Congress (`districtCacheKey`), so a state with no map of the
    /// bill's Congress looks for one only once.
    private var districtCache: [String: VoterMapGeometry] = [:]

    static func normalizedStateCode(_ raw: String) -> String? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard cleaned.count == 2 else { return nil }
        guard cleaned.range(of: "^[A-Z]{2}$", options: .regularExpression) != nil else { return nil }
        return cleaned
    }

    static func decodeGeometry(from data: Data, resourceName: String = "inline") throws -> VoterMapGeometry {
        do {
            return try JSONDecoder.usingDefaultKeys().decode(VoterMapGeometry.self, from: data)
        } catch {
            throw LoadError.invalidPayload(resourceName)
        }
    }

    func nationalGeometry() throws -> VoterMapGeometry {
        try load(
            name: "VoterMapNational",
            subdirectories: ["VoterMap", "Resources/VoterMap", nil]
        )
    }

    /// The districts of `stateCode` as drawn for a bill of `congress` (the bill's own Congress,
    /// `Bill.congressNumber`, never the calendar's): from the 120th Congress on, the map of the latest
    /// Congress in `redrawnDistrictCongresses` up to the bill's when the state has one, else the base file. A
    /// bill of the 119th Congress, or of no known Congress, gets the base file.
    func districtGeometry(stateCode: String, congress: Int? = nil) throws -> VoterMapGeometry {
        guard let stateCode = Self.normalizedStateCode(stateCode) else {
            throw LoadError.invalidStateCode
        }
        let key = Self.districtCacheKey(stateCode: stateCode, congress: congress)
        if let cached = districtCache[key] {
            return cached
        }

        let names = Self.districtResourceNames(stateCode: stateCode, congress: congress)
        for name in names {
            if let geometry = try loadIfPresent(name: name, subdirectories: Self.districtSubdirectories) {
                districtCache[key] = geometry
                return geometry
            }
        }
        throw LoadError.missingResource(Self.resourceKey(name: names.last ?? key, subdirectories: Self.districtSubdirectories))
    }

    /// The district files to try for a bill of `congress`, in order: the maps of the redrawn Congresses up to
    /// the bill's, latest first ("VoterMapDistricts_TX_120"), then the base file ("VoterMapDistricts_TX").
    static func districtResourceNames(stateCode: String, congress: Int?) -> [String] {
        let base = "VoterMapDistricts_\(stateCode)"
        guard let congress else { return [base] }
        let redrawn = redrawnDistrictCongresses.filter { $0 <= congress }.sorted(by: >)
        return redrawn.map { "\(base)_\($0)" } + [base]
    }

    /// The district cache's key: the state and the bill's Congress ("TX|120"; "TX|-" for no Congress).
    static func districtCacheKey(stateCode: String, congress: Int?) -> String {
        "\(stateCode)|\(congress.map(String.init) ?? "-")"
    }

    private static func resourceKey(name: String, subdirectories: [String?]) -> String {
        "\(name)|\(subdirectories.map { $0 ?? "<root>" }.joined(separator: ","))"
    }

    private func load(name: String, subdirectories: [String?]) throws -> VoterMapGeometry {
        guard let geometry = try loadIfPresent(name: name, subdirectories: subdirectories) else {
            throw LoadError.missingResource(Self.resourceKey(name: name, subdirectories: subdirectories))
        }
        return geometry
    }

    /// The file `name` decoded, or nil when no bundle has it. A file that is there but does not decode throws.
    private func loadIfPresent(name: String, subdirectories: [String?]) throws -> VoterMapGeometry? {
        let cacheKey = Self.resourceKey(name: name, subdirectories: subdirectories)
        if let cached = cache[cacheKey] {
            return cached
        }

        let bundles = [Bundle.main, Bundle(for: BundleToken.self)]

        for bundle in bundles {
            for subdirectory in subdirectories {
                if let url = bundle.url(forResource: name, withExtension: "json", subdirectory: subdirectory) {
                    do {
                        let data = try Data(contentsOf: url)
                        let decoded = try Self.decodeGeometry(from: data, resourceName: cacheKey)
                        cache[cacheKey] = decoded
                        return decoded
                    } catch let loadError as LoadError {
                        throw loadError
                    } catch {
                        throw LoadError.invalidPayload(cacheKey)
                    }
                }
            }
        }

        return nil
    }
}

private final class BundleToken {}
