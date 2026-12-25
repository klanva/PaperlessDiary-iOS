import Foundation

/// Immutable details reviewed on the confirmation screen. A refresh or a profile switch
/// between review and submission must not silently change either side of the transfer.
public struct FoodTransferReview: Equatable, Sendable {
    public let educationId: Int
    public let source: FoodAccountDTO
    public let destination: FoodAccountDTO
    public let amount: Decimal
    public let sourceAfter: Decimal
    public let destinationAfter: Decimal

    public init(educationId: Int, from: String, to: String, amount: Decimal, accounts: [FoodAccountDTO]) throws {
        try FoodTransfer.validate(from: from, to: to, amount: amount, accounts: accounts)
        guard educationId > 0, accounts.filter({ $0.id == from || $0.id == to }).count == 2,
              let source = accounts.first(where: { $0.id == from }),
              let destination = accounts.first(where: { $0.id == to }),
              let available = source.numericBalance, let receiving = destination.numericBalance else {
            throw DiaryAPIError.serverMessage("Обновите оба счёта перед переводом.")
        }
        self.educationId = educationId
        self.source = source
        self.destination = destination
        self.amount = amount
        self.sourceAfter = available - amount
        self.destinationAfter = receiving + amount
    }

    public func validateCurrent(educationId: Int, accounts: [FoodAccountDTO]) throws {
        guard let current = try? Self(educationId: educationId, from: source.id, to: destination.id,
                                      amount: amount, accounts: accounts), current == self else {
            throw DiaryAPIError.serverMessage("Данные изменились. Проверьте счета и подтвердите перевод ещё раз.")
        }
    }
}

public enum FoodTransferIssue: LocalizedError, Equatable, Sendable {
    case needsAgreement
    case agreementUnavailable
    case statusUnknown

    public var errorDescription: String? {
        switch self {
        case .needsAgreement:
            return "Проверьте условия сервиса питания на школьном портале. Перевод не отправлен."
        case .agreementUnavailable:
            return "Не удалось проверить согласие с условиями питания. Перевод не отправлен."
        case .statusUnknown:
            return "Нет подтверждения от сервиса. Сначала проверьте остатки на обоих счетах."
        }
    }
}

public enum FoodTransfer {
    static func checkStatus(code: FlexibleString?, message: String?) throws {
        let value = code?.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let detail = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if ["0", "ok", "success", "error_success"].contains(value) || (value.isEmpty && detail.isEmpty) { return }
        throw DiaryAPIError.serverMessage(detail.isEmpty ? "Сервис питания временно недоступен." : detail)
    }

    /// Adaptive transfer presets: `[100, 200, 500]` when balance is `>= 500 ₽`, `[50, 100, 200]` below `500 ₽`.
    /// The full balance is one option, even when it coincides with a preset.
    /// A balance over the service limit must never be shown as "Всё".
    public static func quickAmounts(available: Decimal?) -> [Decimal] {
        guard let available, !available.isNaN, available > 0 else { return [] }
        let limit = min(available, 1_000_000)
        let presets: [Decimal] = available >= 500 ? [100, 200, 500] : [50, 100, 200]
        let amounts = presets.filter { $0 < limit }
        return limit.exponent >= -2 ? amounts + [limit] : amounts
    }

    public static func inputText(_ amount: Decimal) -> String {
        let text = NSDecimalNumber(decimal: amount).stringValue.replacingOccurrences(of: ".", with: ",")
        return text.suffix(2).first == "," ? text + "0" : text
    }

    public static func parseAmount(_ input: String) -> Decimal? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard value.range(of: #"^[0-9]{1,7}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let amount = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")),
              amount > 0, amount <= 1_000_000 else { return nil }
        return amount
    }

    public static func validate(from: String, to: String, amount: Decimal, accounts: [FoodAccountDTO]) throws {
        guard !from.isEmpty, !to.isEmpty, from != to,
              let source = accounts.first(where: { $0.id == from }), accounts.contains(where: { $0.id == to }) else {
            throw DiaryAPIError.serverMessage("Выберите два разных счёта.")
        }
        guard !amount.isNaN, amount > 0, amount <= 1_000_000, amount.exponent >= -2 else {
            throw DiaryAPIError.serverMessage("Введите сумму с точностью до копеек.")
        }
        guard let available = source.numericBalance else {
            throw DiaryAPIError.serverMessage("Обновите баланс перед переводом.")
        }
        guard amount <= available else { throw DiaryAPIError.serverMessage("Недостаточно средств на счёте.") }
    }

    /// Never change the user's agreement settings. Only an unambiguous positive
    /// status from the service permits the separate, already reviewed request.
    static func requireAgreement(_ data: Data) throws {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FoodTransferIssue.agreementUnavailable
        }
        var levels = [root]
        if let nested = root["data"] as? [String: Any] { levels.append(nested) }
        var approved = false
        for level in levels {
            if let code = level["errorCode"], !(code is NSNull),
               !["0", "ok", "success", "error_success"].contains(String(describing: code).lowercased()) {
                throw FoodTransferIssue.agreementUnavailable
            }
            if let text = level["errorMessage"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw FoodTransferIssue.agreementUnavailable
            }
            if let success = level["success"], (success as? Bool) != true { throw FoodTransferIssue.agreementUnavailable }
            for field in ["agreed", "result"] where level[field] != nil {
                guard let value = level[field] as? Bool else { throw FoodTransferIssue.agreementUnavailable }
                guard value else { throw FoodTransferIssue.needsAgreement }
                approved = true
            }
        }
        guard approved else { throw FoodTransferIssue.agreementUnavailable }
    }

    static func checkResponse(_ data: Data) throws {
        let unknown = FoodTransferIssue.statusUnknown
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw unknown }
        var confirmed = false
        var levels = [root]
        if let nested = root["data"] as? [String: Any] { levels.append(nested) }
        for level in levels {
            let message = (level["errorMessage"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rejected: any Error = message.isEmpty ? unknown : DiaryAPIError.serverMessage(message)
            if let code = level["errorCode"], !(code is NSNull) {
                let value = String(describing: code).lowercased()
                guard ["0", "ok", "success", "error_success"].contains(value) else { throw rejected }
                confirmed = true
            } else if !message.isEmpty { throw rejected }
            if let flag = level["success"] {
                guard (flag as? Bool) == true else { throw rejected }
                confirmed = true
            }
            if let identifier = level["transactionId"] ?? level["transactionid"] {
                let id = (identifier as? String ?? (identifier as? NSNumber)?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !id.isEmpty && id != "0" { confirmed = true }
            }
        }
        guard confirmed else { throw unknown }
    }
}
