import Foundation

public enum FoodTransfer {
    static func checkStatus(code: FlexibleString?, message: String?) throws {
        let value = code?.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let detail = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if ["0", "ok", "success", "error_success"].contains(value) || (value.isEmpty && detail.isEmpty) { return }
        throw DiaryAPIError.serverMessage(detail.isEmpty ? "Сервис питания временно недоступен." : detail)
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

    static func checkResponse(_ data: Data) throws {
        let unknown = DiaryAPIError.serverMessage("Сервер не подтвердил перевод. Проверьте баланс перед повтором.")
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw unknown }
        var confirmed = false
        var levels = [root]
        if let nested = root["data"] as? [String: Any] { levels.append(nested) }
        for level in levels {
            let message = (level["errorMessage"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rejected = message.isEmpty ? unknown : DiaryAPIError.serverMessage(message)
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
