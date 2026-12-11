import XCTest
@testable import Billboard

final class VoterMapGeometryLoaderTests: XCTestCase {
    func testDecodeGeometryFromInlinePayload() throws {
        let json = """
        {
          "version": 1,
          "canvas": { "width": 100, "height": 50 },
          "features": [
            {
              "id": "CA",
              "label": "CA",
              "polygons": [
                {
                  "rings": [
                    [[0,0],[10,0],[10,10],[0,10]]
                  ]
                }
              ],
              "bbox": { "minX": 0, "minY": 0, "maxX": 10, "maxY": 10 }
            }
          ]
        }
        """

        let data = Data(json.utf8)
        let decoded = try VoterMapGeometryLoader.decodeGeometry(from: data)

        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.features.count, 1)
        XCTAssertEqual(decoded.features.first?.id, "CA")
    }

    func testDecodeGeometryInvalidPayloadThrows() {
        let data = Data("{\"bad\":true}".utf8)
        XCTAssertThrowsError(try VoterMapGeometryLoader.decodeGeometry(from: data)) { error in
            guard case VoterMapGeometryLoader.LoadError.invalidPayload = error else {
                XCTFail("Expected invalidPayload error, got \(error)")
                return
            }
        }
    }

    func testDistrictGeometryMissingResourceThrows() async {
        do {
            _ = try await VoterMapGeometryLoader.shared.districtGeometry(stateCode: "ZZ")
            XCTFail("Expected missing resource error")
        } catch let error as VoterMapGeometryLoader.LoadError {
            guard case .missingResource = error else {
                XCTFail("Expected missingResource error, got \(error)")
                return
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testNationalAndStateGeometryAssetsLoad() async throws {
        let national = try await VoterMapGeometryLoader.shared.nationalGeometry()
        XCTAssertFalse(national.features.isEmpty)
        XCTAssertTrue(national.features.contains(where: { $0.id == "CA" }))

        let californiaDistricts = try await VoterMapGeometryLoader.shared.districtGeometry(stateCode: "CA")
        XCTAssertTrue(californiaDistricts.features.contains(where: { $0.id == "CA-01" }))
        XCTAssertTrue(californiaDistricts.features.contains(where: { $0.id == "CA-52" }))
    }

    func testFeatureBoundsCoverAllFeatures() throws {
        let json = """
        {
          "version": 1,
          "canvas": { "width": 100, "height": 50 },
          "features": [
            {
              "id": "CA",
              "label": "CA",
              "polygons": [
                {
                  "rings": [
                    [[10,10],[20,10],[20,20],[10,20]]
                  ]
                }
              ],
              "bbox": { "minX": 10, "minY": 10, "maxX": 20, "maxY": 20 }
            },
            {
              "id": "NV",
              "label": "NV",
              "polygons": [
                {
                  "rings": [
                    [[30,5],[40,5],[40,25],[30,25]]
                  ]
                }
              ],
              "bbox": { "minX": 30, "minY": 5, "maxX": 40, "maxY": 25 }
            }
          ]
        }
        """

        let data = Data(json.utf8)
        let decoded = try VoterMapGeometryLoader.decodeGeometry(from: data)

        XCTAssertEqual(decoded.featureBounds.minX, 10)
        XCTAssertEqual(decoded.featureBounds.minY, 5)
        XCTAssertEqual(decoded.featureBounds.maxX, 40)
        XCTAssertEqual(decoded.featureBounds.maxY, 25)
    }

    // MARK: - Maps by the bill's Congress (REL-46 A7, approved 2026-11-23)

    /// The nine states that drew new House maps for the 120th Congress, with their seats (the same for the 119th
    /// and 120th Congresses, from the 2020 census).
    static let redrawnDistrictCounts = ["AL": 7, "CA": 52, "FL": 28, "LA": 6, "NC": 14, "OH": 15, "TN": 9, "TX": 38, "UT": 4]

    /// The file `name` as the build copies it into the app (the "Copy VoterMap Resources" phase), decoded.
    private func bundledDistrictFile(_ name: String) throws -> VoterMapGeometry {
        let url = try XCTUnwrap(
            Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "VoterMap/Districts"),
            "\(name).json is in the app's VoterMap/Districts"
        )
        return try VoterMapGeometryLoader.decodeGeometry(from: Data(contentsOf: url), resourceName: name)
    }

    func testTheFilesToTryGoFromTheLatestRedrawnCongressUpToTheBillsToTheBaseFile() {
        XCTAssertEqual(VoterMapGeometryLoader.districtResourceNames(stateCode: "TX", congress: nil), ["VoterMapDistricts_TX"])
        XCTAssertEqual(VoterMapGeometryLoader.districtResourceNames(stateCode: "TX", congress: 118), ["VoterMapDistricts_TX"])
        XCTAssertEqual(VoterMapGeometryLoader.districtResourceNames(stateCode: "TX", congress: 119), ["VoterMapDistricts_TX"])
        XCTAssertEqual(
            VoterMapGeometryLoader.districtResourceNames(stateCode: "TX", congress: 120),
            ["VoterMapDistricts_TX_120", "VoterMapDistricts_TX"]
        )
        // A later Congress keeps the latest lines up to it until a newer map is added.
        XCTAssertEqual(
            VoterMapGeometryLoader.districtResourceNames(stateCode: "TX", congress: 121),
            ["VoterMapDistricts_TX_120", "VoterMapDistricts_TX"]
        )
    }

    func testTexasDrawsThe120thCongressMapForItsBillsAndThe119thForOlderOnes() async throws {
        let loader = VoterMapGeometryLoader()
        let redrawn = try bundledDistrictFile("VoterMapDistricts_TX_120")
        let base = try bundledDistrictFile("VoterMapDistricts_TX")
        XCTAssertNotEqual(redrawn, base, "the two maps differ")

        let for120 = try await loader.districtGeometry(stateCode: "TX", congress: 120)
        let for119 = try await loader.districtGeometry(stateCode: "tx", congress: 119)
        let forUnknown = try await loader.districtGeometry(stateCode: "TX", congress: nil)
        let for121 = try await loader.districtGeometry(stateCode: "TX", congress: 121)
        XCTAssertEqual(for120, redrawn)
        XCTAssertEqual(for119, base)
        XCTAssertEqual(forUnknown, base)
        XCTAssertEqual(for121, redrawn)
        // The call without a Congress, as before, is the base file.
        let plain = try await loader.districtGeometry(stateCode: "TX")
        XCTAssertEqual(plain, base)
    }

    func testMissouriKeepsItsBaseFileForThe120thCongress() async throws {
        XCTAssertNil(
            Bundle.main.url(forResource: "VoterMapDistricts_MO_120", withExtension: "json", subdirectory: "VoterMap/Districts"),
            "Missouri has no 120th Congress map"
        )
        let base = try bundledDistrictFile("VoterMapDistricts_MO")
        let loader = VoterMapGeometryLoader()
        let for120 = try await loader.districtGeometry(stateCode: "MO", congress: 120)
        XCTAssertEqual(for120, base)
        // Asked again, the same file.
        let again = try await loader.districtGeometry(stateCode: "MO", congress: 120)
        XCTAssertEqual(again, base)
    }

    /// One loader asked for the same state under two Congresses keeps both answers apart: the cache is keyed by the
    /// state and the Congress, not the state alone.
    func testTheCacheKeyIncludesTheCongress() async throws {
        XCTAssertEqual(VoterMapGeometryLoader.districtCacheKey(stateCode: "TX", congress: 120), "TX|120")
        XCTAssertEqual(VoterMapGeometryLoader.districtCacheKey(stateCode: "TX", congress: nil), "TX|-")
        XCTAssertNotEqual(
            VoterMapGeometryLoader.districtCacheKey(stateCode: "TX", congress: 119),
            VoterMapGeometryLoader.districtCacheKey(stateCode: "TX", congress: 120)
        )

        let loader = VoterMapGeometryLoader()
        let first120 = try await loader.districtGeometry(stateCode: "NC", congress: 120)
        let then119 = try await loader.districtGeometry(stateCode: "NC", congress: 119)
        let again120 = try await loader.districtGeometry(stateCode: "NC", congress: 120)
        XCTAssertEqual(first120, try bundledDistrictFile("VoterMapDistricts_NC_120"))
        XCTAssertEqual(then119, try bundledDistrictFile("VoterMapDistricts_NC"))
        XCTAssertEqual(again120, first120)
    }

    func testAMissingStateStillThrowsMissingResourceForEveryCongress() async {
        for congress in [nil, 119, 120] as [Int?] {
            do {
                _ = try await VoterMapGeometryLoader().districtGeometry(stateCode: "ZZ", congress: congress)
                XCTFail("Expected missing resource error for \(String(describing: congress))")
            } catch let error as VoterMapGeometryLoader.LoadError {
                guard case .missingResource = error else {
                    XCTFail("Expected missingResource error, got \(error)")
                    continue
                }
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
        }
    }

    /// The map loads again when the bill's Congress changes, as it does for the level and the state.
    @MainActor
    func testTheMapsLoadKeyIncludesTheBillsCongress() {
        XCTAssertNotEqual(
            BillStatsHeatMapSection.geometryLoadKey(level: .state, stateCode: "TX", congress: 119),
            BillStatsHeatMapSection.geometryLoadKey(level: .state, stateCode: "TX", congress: 120)
        )
        XCTAssertNotEqual(
            BillStatsHeatMapSection.geometryLoadKey(level: .state, stateCode: "TX", congress: nil),
            BillStatsHeatMapSection.geometryLoadKey(level: .state, stateCode: "TX", congress: 120)
        )
        XCTAssertNotEqual(
            BillStatsHeatMapSection.geometryLoadKey(level: .state, stateCode: "TX", congress: 120),
            BillStatsHeatMapSection.geometryLoadKey(level: .national, stateCode: "TX", congress: 120)
        )
    }

    // MARK: - The 120th Congress files

    /// Exactly the nine redrawn states have a 120th Congress file in the app, and every Congress-numbered file is
    /// of a Congress the loader knows (`redrawnDistrictCongresses`).
    func testOnlyTheNineRedrawnStatesHave120thCongressFiles() throws {
        let urls = try XCTUnwrap(
            Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: "VoterMap/Districts"),
            "the app has VoterMap/Districts"
        )
        let names = urls.map { $0.deletingPathExtension().lastPathComponent }
        var redrawnStates: Set<String> = []
        for name in names {
            let parts = name.split(separator: "_")
            XCTAssertTrue(parts.count == 2 || parts.count == 3, name)
            XCTAssertEqual(parts.first, "VoterMapDistricts", name)
            guard parts.count == 3 else { continue }
            let congress = try XCTUnwrap(Int(parts[2]), name)
            XCTAssertTrue(VoterMapGeometryLoader.redrawnDistrictCongresses.contains(congress), name)
            XCTAssertTrue(names.contains("VoterMapDistricts_\(parts[1])"), "\(name) has a base file")
            if congress == 120 {
                redrawnStates.insert(String(parts[1]))
            }
        }
        XCTAssertEqual(redrawnStates, Set(Self.redrawnDistrictCounts.keys))
        XCTAssertEqual(names.count, 51 + 9, "51 base files and nine 120th Congress files")
    }

    /// Each 120th Congress file decodes, has one feature per seat with the ids of its base file (`TX-01` ...
    /// `TX-38`, the scheme `VoterMapStyling.canonicalDistrictRegionID` joins on), and draws inside its canvas.
    func testEach120thCongressFileDecodesWithTheBaseFilesIdsInsideTheCanvas() throws {
        for (state, seats) in Self.redrawnDistrictCounts.sorted(by: { $0.key < $1.key }) {
            let redrawn = try bundledDistrictFile("VoterMapDistricts_\(state)_120")
            let base = try bundledDistrictFile("VoterMapDistricts_\(state)")

            XCTAssertEqual(redrawn.version, 1, state)
            XCTAssertEqual(redrawn.canvas, base.canvas, state)
            XCTAssertEqual(redrawn.canvas.width, 1000, state)
            XCTAssertEqual(redrawn.canvas.height, 600, state)

            let expectedIDs = (1...seats).map { String(format: "%@-%02d", state, $0) }
            XCTAssertEqual(redrawn.features.map(\.id), expectedIDs, state)
            XCTAssertEqual(base.features.map(\.id), expectedIDs, "\(state): the base file uses the same ids")
            XCTAssertEqual(redrawn.features.map(\.label), expectedIDs, state)
            XCTAssertNotEqual(redrawn.features.map(\.polygons), base.features.map(\.polygons), "\(state): new lines")

            for feature in redrawn.features {
                XCTAssertFalse(feature.polygons.isEmpty, feature.id)
                var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
                for polygon in feature.polygons {
                    XCTAssertFalse(polygon.rings.isEmpty, feature.id)
                    for ring in polygon.rings {
                        XCTAssertGreaterThanOrEqual(ring.count, 4, "\(feature.id): a closed ring has three corners or more")
                        XCTAssertEqual(ring.first, ring.last, "\(feature.id): rings are closed")
                        for point in ring {
                            XCTAssertTrue(
                                (0...redrawn.canvas.width).contains(point.x) && (0...redrawn.canvas.height).contains(point.y),
                                "\(feature.id): \(point) is off the canvas"
                            )
                            minX = min(minX, point.x)
                            minY = min(minY, point.y)
                            maxX = max(maxX, point.x)
                            maxY = max(maxY, point.y)
                        }
                    }
                }
                XCTAssertEqual(
                    feature.bbox,
                    VoterMapBoundingBox(minX: minX, minY: minY, maxX: maxX, maxY: maxY),
                    "\(feature.id): the bbox is the points' extent"
                )
            }
        }
    }
}
