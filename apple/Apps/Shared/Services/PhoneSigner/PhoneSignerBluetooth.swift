import CoreBluetooth
import Foundation
import MoldSignKit

/// Bluetooth LE profile of the phone signer (spec/phone-signer.md §4). The phone is the peripheral and
/// answers only computers it is paired with; Bluetooth pairing/bonding is not used, the records are
/// already authenticated and encrypted above this layer.
enum PhoneSignerBluetooth {
    /// One fixed service for every phone: a per-pairing identifier in advertisements would let a
    /// bystander recognise a particular phone.
    static let service = CBUUID(string: "C19EFC63-1BA4-46FF-BB2F-55999BBA8864")
    /// Computer → phone, write with response.
    static let toPhone = CBUUID(string: "1CD9562E-5253-4A96-9CE7-3913EEC4552F")
    /// Phone → computer, notifications.
    static let toComputer = CBUUID(string: "008CA4F3-59A5-403D-9C3F-425C69157B08")

    /// The longest attribute value: no write or notification carries more, whatever packet size was
    /// negotiated (a 517-byte packet has room for 514 bytes, and the other side refuses them).
    static let maximumPiece = 512

    enum Availability: Equatable { case unknown, ready, poweredOff, unauthorized, unsupported }

    static func availability(_ state: CBManagerState) -> Availability {
        switch state {
        case .poweredOn: return .ready
        case .poweredOff: return .poweredOff
        case .unauthorized: return .unauthorized
        case .unsupported: return .unsupported
        default: return .unknown
        }
    }

    /// `data` cut to what one write or notification carries.
    static func pieces(_ data: Data, size: Int) -> [Data] {
        let step = min(max(1, size), maximumPiece)
        return stride(from: 0, to: data.count, by: step).map { start in
            Data(data[(data.startIndex + start)..<(data.startIndex + min(start + step, data.count))])
        }
    }
}

/// One conversation over a Bluetooth connection: the carrier-independent record link of the core.
typealias BluetoothRecordLink = PhoneSignerRecordLink
