import Foundation
import Testing

@testable import KawaCADApp

@Test("未保存の復旧スナップショットは次の起動でも候補に残る")
func committedSnapshotIsAvailableToNextRecoveryAdapter() throws {
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("KawaCAD-Recovery-Test-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let configuration = DocumentRecoveryConfiguration(
    baseDirectoryURL: directory, saveDelay: 0, maxDirtyDelay: 0, retentionInterval: 3600,
    maxDocuments: 4)
  let snapshot = Data(
    """
    {"fileFormatVersion":"0.1.0","schemaVersion":"0.1.0","document":{"id":"test","unit":"mm"}}
    """.utf8)
  let adapter = DocumentRecoveryAdapter(configuration: configuration)
  _ = try adapter.commitSnapshot(
    recoveryID: "unsaved-session", documentID: "test", displayName: "未保存の図面",
    originalDocumentURL: nil, contentFingerprint: snapshot, versionInfo: nil, appVersion: "test"
  ) { url in
    do {
      try snapshot.write(to: url)
      return .success(())
    } catch {
      return .failure(error.localizedDescription)
    }
  }.get()

  let candidates = DocumentRecoveryAdapter(configuration: configuration).loadCandidates()
  #expect(candidates.count == 1)
  let candidate = try #require(candidates.first)
  #expect(candidate.displayName == "未保存の図面")
  #expect(candidate.originalDocumentURL == nil)
  guard case .recoverable(let snapshotURL) = candidate.status else {
    Issue.record("保存したスナップショットを復旧候補として開けません")
    return
  }
  #expect(try Data(contentsOf: snapshotURL) == snapshot)
}
