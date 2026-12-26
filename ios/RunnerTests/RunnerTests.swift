import Foundation
import Testing

/// Runs inside the app, after `AppDelegate` finished launching.
struct RunnerTests {

  @Test func savedDataIsExcludedFromBackup() throws {
    let folder = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
    #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
  }

  @Test(arguments: ["en", "de", "es", "fr", "it"])
  func permissionReasonsAreTranslated(language: String) throws {
    let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
    let strings = try #require(Bundle(path: path))
    for key in ["NSCameraUsageDescription", "NSLocalNetworkUsageDescription"] {
      #expect(strings.localizedString(forKey: key, value: nil, table: "InfoPlist") != key)
    }
  }
}
