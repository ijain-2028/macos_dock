import XCTest
@testable import DockCore

final class ConfigDecodingTests: XCTestCase {
    func testAllEmbeddedExamplesDecodeAndValidateWithoutErrors() throws {
        XCTAssertFalse(Embedded.examples.isEmpty)
        for example in Embedded.examples {
            let config = try ConfigCodec.decode(Data(example.json.utf8))
            let errors = ConfigValidator.validate(config).filter { $0.severity == .error }
            XCTAssertEqual(errors, [], "\(example.name) has errors: \(errors)")
        }
    }

    func testMissingFieldsFallBackToDefaults() throws {
        let json = #"{"profiles":[{"name":"Tiny","items":[{"type":"app","bundleId":"com.apple.Safari"}]}]}"#
        let config = try ConfigCodec.decode(Data(json.utf8))
        XCTAssertEqual(config.schemaVersion, DockSchema.currentVersion)
        XCTAssertEqual(config.profiles[0].id, "tiny")
        XCTAssertEqual(config.activeProfileId, "tiny")
        XCTAssertEqual(config.profiles[0].appearance, Appearance())
        XCTAssertEqual(config.profiles[0].behavior, Behavior())
        XCTAssertEqual(config.global, GlobalSettings())
        XCTAssertEqual(config.profiles[0].items[0].id, "com.apple.Safari")
    }

    func testRunningAppsDisplayDefaultsToStackAndRoundTrips() throws {
        let json = #"{"profiles":[{"name":"A","items":[]},{"name":"B","items":[],"behavior":{"runningAppsDisplay":"inline"}}]}"#
        let config = try ConfigCodec.decode(Data(json.utf8))
        XCTAssertEqual(config.profiles[0].behavior.runningAppsDisplay, .stack)
        XCTAssertEqual(config.profiles[1].behavior.runningAppsDisplay, .inline)
        XCTAssertEqual(try ConfigCodec.decode(try ConfigCodec.encode(config)), config)
    }

    func testScrollAndFocusSettingsDefaultsAndValidation() throws {
        var config = try ConfigCodec.decode(Data(#"{"profiles":[{"name":"A","items":[]}]}"#.utf8))
        XCTAssertTrue(config.global.scrollAppActions)
        XCTAssertTrue(config.global.focusTint)
        XCTAssertNil(config.global.focusTintColor)
        config.global.focusTintColor = "purple"
        XCTAssertTrue(ConfigValidator.validate(config).contains { $0.path == "global.focusTintColor" && $0.severity == .error })
    }

    func testDuplicateItemIdsAreMadeUnique() throws {
        let json = #"{"profiles":[{"name":"A","items":[{"type":"separator"},{"type":"separator"},{"type":"separator"}]}]}"#
        let ids = try ConfigCodec.decode(Data(json.utf8)).profiles[0].items.map(\.id)
        XCTAssertEqual(ids, ["separator", "separator-2", "separator-3"])
    }

    func testDuplicateProfileIdsAreMadeUnique() throws {
        let json = #"{"profiles":[{"id":"w","name":"A","items":[]},{"id":"w","name":"B","items":[]}]}"#
        XCTAssertEqual(try ConfigCodec.decode(Data(json.utf8)).profiles.map(\.id), ["w", "w-2"])
    }

    func testRoundTrip() throws {
        let original = DockConfig.makeDefault()
        let decoded = try ConfigCodec.decode(try ConfigCodec.encode(original))
        XCTAssertEqual(original, decoded)
    }

    func testItemEncodingIsFlatWithTypeDiscriminator() throws {
        let data = try JSONEncoder().encode(DockItem.folder("~/Downloads", display: .grid))
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(obj["type"] as? String, "folder")
        XCTAssertEqual(obj["path"] as? String, "~/Downloads")
        XCTAssertEqual(obj["display"] as? String, "grid")
    }

    func testUnknownWidgetKindGivesReadableError() {
        let json = #"{"profiles":[{"name":"A","items":[{"type":"widget","kind":"gpu"}]}]}"#
        XCTAssertThrowsError(try ConfigCodec.decode(Data(json.utf8))) { error in
            let message = ConfigCodec.describe(error)
            XCTAssertTrue(message.contains("profiles[0].items[0]"), message)
        }
    }
}

final class MigrationTests: XCTestCase {
    func testBareProfileIsWrapped() throws {
        let json = #"{"name":"Solo","items":[{"type":"trash"}]}"#
        XCTAssertEqual(try ConfigCodec.decode(Data(json.utf8)).profiles.map(\.name), ["Solo"])
    }

    func testArrayOfProfilesIsWrapped() throws {
        let json = #"[{"name":"A","items":[]},{"name":"B","items":[]}]"#
        XCTAssertEqual(try ConfigCodec.decode(Data(json.utf8)).profiles.count, 2)
    }

    func testV1FolderStacksMigrateToFolderIcon() throws {
        let json = #"{"schemaVersion":1,"profiles":[{"name":"A","items":[{"type":"folder","path":"~/Downloads","preview":"stack"},{"type":"folder","path":"~/Documents"}]}]}"#
        let config = try ConfigCodec.decode(Data(json.utf8))
        XCTAssertEqual(config.schemaVersion, 2)
        for item in config.profiles[0].items {
            guard case .folder(let f) = item.content else { return XCTFail("expected folder") }
            XCTAssertEqual(f.preview, .icon)
        }
    }

    func testV2KeepsExplicitStackPreview() throws {
        let json = #"{"schemaVersion":2,"profiles":[{"name":"A","items":[{"type":"folder","path":"~/Downloads","preview":"stack"}]}]}"#
        guard case .folder(let f) = try ConfigCodec.decode(Data(json.utf8)).profiles[0].items[0].content else { return XCTFail() }
        XCTAssertEqual(f.preview, .stack)
    }

    func testNewerVersionIsRejected() {
        let json = #"{"schemaVersion":99,"profiles":[]}"#
        XCTAssertThrowsError(try ConfigCodec.decode(Data(json.utf8))) { error in
            XCTAssertEqual(error as? ConfigMigrator.MigrationError, .newerThanSupported(99))
        }
    }
}

final class ExtractionTests: XCTestCase {
    func testExtractsJSONFromAgentMarkdownReply() throws {
        let reply = """
        Here's your dock! I removed Xcode because it isn't installed.

        ```json
        {"profiles":[{"name":"Work","items":[{"type":"app","bundleId":"com.apple.Safari"}]}]}
        ```

        Let me know if you want changes.
        """
        XCTAssertEqual(try ConfigCodec.decode(text: reply).profiles[0].name, "Work")
    }

    func testPrefersConfigBlockOverOtherCodeBlocks() throws {
        let reply = """
        ```json
        {"note": "not a config"}
        ```
        ```json
        {"profiles":[{"name":"Real","items":[]}]}
        ```
        """
        XCTAssertEqual(try ConfigCodec.decode(text: reply).profiles[0].name, "Real")
    }

    func testNoJSON() {
        XCTAssertThrowsError(try ConfigCodec.decode(text: "sorry, I can't help")) { error in
            XCTAssertEqual(error as? ConfigCodec.ImportError, .noJSONFound)
        }
    }
}

final class ValidatorTests: XCTestCase {
    func testReportsMissingAppsAndBadValues() {
        var config = DockConfig.makeDefault(pinnedBundleIds: ["com.example.missing"])
        config.profiles[0].appearance.iconSize = 500
        config.profiles[0].tint = "blue"
        config.profiles[0].items.append(.link("not a url", label: "Bad"))
        let env = ValidationEnvironment(
            appExists: { $0 != "com.example.missing" },
            pathExists: { _ in true },
            symbolExists: { _ in true }
        )
        let issues = ConfigValidator.validate(config, environment: env)
        XCTAssertTrue(issues.contains { $0.severity == .warning && $0.message.contains("com.example.missing") })
        XCTAssertTrue(issues.contains { $0.severity == .error && $0.path.hasSuffix("iconSize") })
        XCTAssertTrue(issues.contains { $0.severity == .error && $0.path.hasSuffix("tint") })
        XCTAssertTrue(issues.contains { $0.severity == .error && $0.message.contains("valid URL") })
    }

    func testWarnsWhenMultipleProfilesLackSwitcher() {
        let config = DockConfig(activeProfileId: "a", profiles: [
            Profile(id: "a", name: "A", items: [.trash]),
            Profile(id: "b", name: "B", items: [.trash, .profileSwitcher]),
        ])
        let issues = ConfigValidator.validate(config)
        XCTAssertEqual(issues.filter { $0.message.contains("profileSwitcher") }.map(\.path), ["profiles[0].items"])
    }

    func testHexColor() {
        XCTAssertNotNil(HexColor.parse("#fff"))
        XCTAssertNotNil(HexColor.parse("7AA2FF"))
        XCTAssertNotNil(HexColor.parse("#7AA2FF80"))
        XCTAssertNil(HexColor.parse("#12"))
        XCTAssertEqual(HexColor.format(r: 1, g: 0, b: 0.5), "#FF0080")
    }
}

final class MergeTests: XCTestCase {
    let current = DockConfig.makeDefault()

    func testAddProfilesRenamesConflictsAndActivatesFirstNew() {
        let incoming = DockConfig(activeProfileId: "main", profiles: [Profile(id: "main", name: "Imported", items: [])])
        let merged = ConfigMerge.apply(incoming, to: current, mode: .addProfiles)
        XCTAssertEqual(merged.profiles.map(\.id), ["main", "focus", "main-2"])
        XCTAssertEqual(merged.activeProfileId, "main-2")
    }

    func testReplaceActiveKeepsId() {
        let incoming = DockConfig(activeProfileId: "x", profiles: [Profile(id: "x", name: "New", items: [.trash])])
        let merged = ConfigMerge.apply(incoming, to: current, mode: .replaceActiveProfile)
        XCTAssertEqual(merged.profiles[0].id, "main")
        XCTAssertEqual(merged.profiles[0].name, "New")
        XCTAssertEqual(merged.profiles.count, 2)
    }

    func testDiffMentionsNewAndRemovedProfiles() {
        let incoming = DockConfig(activeProfileId: "x", profiles: [Profile(id: "x", name: "New", items: [])])
        let lines = ConfigDiff.summarize(from: current, to: ConfigMerge.apply(incoming, to: current, mode: .replaceAll))
        XCTAssertTrue(lines.contains { $0.hasPrefix("+") && $0.contains("New") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("-") && $0.contains("Main") })
    }
}

final class AgentKitTests: XCTestCase {
    func testDocumentContainsSchemaAppsAndCurrentConfig() throws {
        let doc = AgentKit.makeDocument(
            current: .makeDefault(),
            installedApps: [InstalledApp(name: "Safari", bundleId: "com.apple.Safari")]
        )
        XCTAssertTrue(doc.contains("\"$schema\""))
        XCTAssertTrue(doc.contains("`com.apple.Safari`"))
        XCTAssertTrue(doc.contains("\"activeProfileId\""))
        // The document itself must be importable: if the user pastes the kit straight back,
        // the extractor should find the "current config" block.
        XCTAssertNoThrow(try ConfigCodec.decode(text: doc))
    }
}
