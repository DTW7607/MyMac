#if DEBUG
import AppIntents
import RemoteProtocol
import UIKit

/// Read-only physical device checks for an isolated build launched by Xcode.
/// Calls the actual intent handlers without relying on the Shortcuts editor.
@MainActor
enum IntentDiagnostics {
    static func runIfRequested() {
        guard RemoteService.isolated,
              ProcessInfo.processInfo.environment["LAZY_VERIFY_INTENTS"] == "1" else { return }
        Task {
            let startedInBackground = UIApplication.shared.applicationState == .background
            var report: [String: String] = [
                "background": String(startedInBackground),
                "timestamp": String(Date().timeIntervalSince1970)
            ]
            do {
                let status = try await ReadMacStatus().perform()
                let initial = status.value
                let cached = SystemController.shared.cache
                let actual = cached?.state
                if var value = cached {
                    report["widgetOnline"] = String(value.isOnline(at: .now))
                    report["widgetExpires"] = String(!value.isOnline(at: value.time.addingTimeInterval(360)))
                    value.onlineUntil = nil
                    report["widgetDisconnect"] = String(!value.isOnline(at: .now))
                }
                report["status"] = String(initial?.success == true)
                report["snapshot"] = String(actual != nil && initial?.volume == actual?.volume
                    && initial?.battery == actual?.battery && initial?.wifiName == actual?.ssid
                    && initial?.wifiEnabled == actual?.wifi)
                report["volume"] = String(initial?.volume != nil)
                report["battery"] = String(initial?.battery != nil)
                report["wifiName"] = String(initial?.wifiName != nil)
                let listing = await SystemController.shared.request(.actions)
                report["actions"] = listing.status.rawValue
                report["count"] = String(listing.actions?.count ?? 0)
                let networks = try await ScanMacNetworks().perform()
                report["scanCount"] = String(networks.value?.count ?? 0)
                report["scan"] = String(networks.value?.isEmpty == false &&
                    networks.value?.allSatisfy { !$0.wifiName.isEmpty } == true)
                let detail = GetMacDetails()
                detail.detail = .name
                report["detail"] = String(try await detail.perform().value?.isEmpty == false)
                // Invalid identifier exercises the failure path without executing anything.
                let invalid = RunMacOperation()
                invalid.operation = OperationOption(id: "invalid", name: "Invalid")
                let failure = try await invalid.perform()
                let error = failure.value
                report["structuredFailure"] = String(error?.success == false && error?.error != nil)
                let again = try await ReadMacStatus().perform()
                report["continued"] = String(again.value?.success == true)
            } catch {
                report["error"] = "Cannot read intent result"
            }
            report["endedInBackground"] = String(UIApplication.shared.applicationState == .background)
            // No names, credentials, returned values or script data in diagnostics.
            UserDefaults.standard.set(report, forKey: "IntentDiagnostics")
        }
    }
}
#endif
