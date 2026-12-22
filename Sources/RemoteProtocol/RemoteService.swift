import CoreBluetooth
import Foundation

/// The BLE service the Mac advertises and the iPhone looks for.
///
/// These are computed rather than stored because `CBUUID` is a non-Sendable class,
/// which a `static let` cannot hold under strict concurrency.
public enum RemoteService {
    public static let isolated = Bundle.main.object(forInfoDictionaryKey: "LazyIsolatedBuild") as? String == "YES"

    // A locally signed development pair can run alongside an installed release.
    // Never scan the other service as a fallback.
    static func serviceID(isolated: Bool) -> String {
        isolated ? "7B97917D-AC8A-4C97-972E-F86859DF714E" : "CD7662C9-9F43-489F-BDD2-9E82E334D46B"
    }

    public static var uuid: CBUUID { CBUUID(string: serviceID(isolated: isolated)) }

    public static var secureControlUUID: CBUUID { CBUUID(string: "64B1C682-BC10-48CF-93F5-8242F02396DD") }
    public static var secureInputUUID: CBUUID { CBUUID(string: "3F728627-E19A-4DF6-84CB-81E06DA0C7E9") }

    public static var systemV1: CBUUID { CBUUID(string: "CD8B3751-BD8A-4019-A62A-436D5CCED4F2") }

    public static var nativeControls: CBUUID { CBUUID(string: "26C518B7-E13C-430B-BBF7-BDC2A5D698B8") }
    public static var networkDetails: CBUUID { CBUUID(string: "60CFD98E-F10D-4ECF-895F-F45C9F70556B") }
    public static var levelPreview: CBUUID { CBUUID(string: "83BD97CA-2765-4C9E-A90A-527C897CC09D") }
    public static var siriDismiss: CBUUID { CBUUID(string: "14300437-53EA-4F97-960E-58C159586CCC") }
    public static var siriText: CBUUID { CBUUID(string: "6F139BC2-387E-4986-A7AB-4A965A56A3F1") }
    public static var interactiveControls: CBUUID { CBUUID(string: "48555FB0-0C1E-412F-A2DA-50C80D8771D4") }
    public static var shortcutControls: CBUUID { CBUUID(string: "00D7BE10-6BF2-4CAF-B010-DAA9BC2B7B0F") }
    public static var extendedDetails: CBUUID { CBUUID(string: "065DA5B2-6A9B-4358-8D97-28BB06D0AF50") }
    public static var instantHotspot: CBUUID { CBUUID(string: "2C81D751-1243-40BE-80A8-B1D9B9E5953F") }
    public static var hotspotProfiles: CBUUID { CBUUID(string: "9B410250-ED76-4635-A3E3-B9657E2B903D") }
    public static var profileScan: CBUUID { CBUUID(string: "9586D9DC-F22F-49C0-A653-231F66B2474B") }

    public static let defaultName = "MyMac"
}
