import Foundation

/// What the user saved about themselves, to fill forms with. It stays on this iPhone.
struct MyDetails: Codable, Equatable {
    var firstName = ""
    var lastName = ""
    var email = ""
    var phone = ""
    var street = ""
    var city = ""
    var state = ""
    var zip = ""
    var country = ""
    var birthDate = ""
    var company = ""

    var fullName: String { [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ") }

    var isEmpty: Bool { self == MyDetails() }
}

/// Fills form fields from the saved details by reading what each field is called.
enum AutoFill {
    static let key = "myDetails"

    static func load(from defaults: UserDefaults = .standard) -> MyDetails {
        guard let data = defaults.data(forKey: key), let details = try? JSONDecoder().decode(MyDetails.self, from: data) else { return MyDetails() }
        return details
    }

    static func save(_ details: MyDetails, to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(details) { defaults.set(data, forKey: key) }
    }

    enum Kind: Equatable {
        case firstName, lastName, fullName, email, phone, street, city, state, zip, country, birthDate, company, today
    }

    /// The words of a field name: "client_firstName" → client, first, name. Pure, tested.
    static func words(in name: String) -> [String] {
        var out: [String] = []
        var word = ""
        var lastWasLower = false
        for character in name {
            if character.isLetter {
                if character.isUppercase && lastWasLower && !word.isEmpty {
                    out.append(word)
                    word = ""
                }
                word.append(contentsOf: character.lowercased())
                lastWasLower = character.isLowercase
            } else {
                if !word.isEmpty { out.append(word) }
                word = ""
                lastWasLower = false
            }
        }
        if !word.isEmpty { out.append(word) }
        return out
    }

    /// What a field asks for, or nil when it is not about the person filling the form. Pure, tested.
    static func kind(ofField name: String) -> Kind? {
        let found = words(in: name)
        let all = Set(found)
        let joined = found.joined()
        func has(_ options: String...) -> Bool { options.contains { all.contains($0) || joined.contains($0) && $0.count > 4 } }
        // Somebody else's details are never guessed.
        if has("spouse", "partner", "emergency", "witness", "landlord", "bank", "reference", "referee", "guardian", "parent",
               "mother", "father", "beneficiary", "signature", "sign", "file", "user", "account") { return nil }
        if has("email", "mail") && !has("address") || has("email") { return .email }
        if has("phone", "mobile", "tel", "telephone", "cell") { return .phone }
        if has("company", "employer", "organization", "organisation", "business", "firm") { return .company }
        // "fname" and "lname" only as whole words: "fullname" has "lname" inside it.
        if has("first", "given", "forename") || all.contains("fname") { return .firstName }
        if has("last", "surname", "family") || all.contains("lname") { return .lastName }
        if has("zip", "postal", "postcode", "pincode", "pin") { return .zip }
        if has("city", "town") { return .city }
        if has("state", "province", "region") { return .state }
        if has("country", "nation") { return .country }
        if has("birth", "dob", "birthday") { return .birthDate }
        if has("address", "street") { return .street }
        // Only a plain "Date" is today; a start or due date is the user’s to choose.
        if found == ["date"] || all.contains("today") { return .today }
        if all.contains("name") || joined.hasSuffix("name") { return .fullName }
        return nil
    }

    /// What to write into a field, or nil when there is nothing saved for it. Pure, tested.
    static func value(forField name: String, details: MyDetails, today: Date = Date()) -> String? {
        guard let kind = kind(ofField: name) else { return nil }
        let text: String
        switch kind {
        case .firstName: text = details.firstName
        case .lastName: text = details.lastName
        case .fullName: text = details.fullName
        case .email: text = details.email
        case .phone: text = details.phone
        case .street: text = details.street
        case .city: text = details.city
        case .state: text = details.state
        case .zip: text = details.zip
        case .country: text = details.country
        case .birthDate: text = details.birthDate
        case .company: text = details.company
        case .today: text = details.isEmpty ? "" : today.formatted(date: .abbreviated, time: .omitted)
        }
        return text.isEmpty ? nil : text
    }
}
