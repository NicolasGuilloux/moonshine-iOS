//
//  SunshineSettingsText.swift
//  Moonshine
//
//  The words of the "Sunshine" settings page (what the app needs when the
//  PC only has Sunshine: SteamGridDB), in French and in English.
//

import Foundation

struct SunshineSettingsText {
    let french: Bool

    /// The device's first preferred language decides.
    init(languages: [String] = Locale.preferredLanguages) {
        french = languages.first?.lowercased().hasPrefix("fr") ?? false
    }

    private func t(_ fr: String, _ en: String) -> String { french ? fr : en }

    var title: String { "Sunshine" }
    var subtitle: String { t("Quand le PC n'a que Sunshine", "When the PC only has Sunshine") }
    var managedBySunlight: String {
        t("Sunlight fournit déjà les jaquettes et les métadonnées (SteamGridDB est géré par Sunlight).",
          "Sunlight already provides the artwork and metadata (SteamGridDB is managed by Sunlight).")
    }
    var artworkSection: String { t("Jaquettes SteamGridDB", "SteamGridDB artwork") }
    var intro: String {
        t("Moonshine peut afficher les jaquettes, fonds et logos de SteamGridDB. Crée un compte gratuit sur steamgriddb.com, puis copie ta clé d'API depuis Préférences › API, et colle-la ici.",
          "Moonshine can show covers, backgrounds and logos from SteamGridDB. Create a free account on steamgriddb.com, copy your API key from Preferences › API, and paste it here.")
    }
    var keyPlaceholder: String { t("Clé d'API", "API key") }
    var paste: String { t("Coller", "Paste") }
    var save: String { t("Enregistrer", "Save") }
    var checking: String { t("Vérification de la clé…", "Checking the key…") }
    var keyAccepted: String { t("Clé valide, les jaquettes arrivent", "Key accepted, the artwork is on its way") }
    var keyRefused: String { t("Clé refusée par SteamGridDB", "SteamGridDB refused the key") }
    var noKeyInClipboard: String { t("Le presse-papiers ne contient pas de clé", "The clipboard holds no key") }
    var enabledToast: String { t("Jaquettes SteamGridDB activées", "SteamGridDB artwork on") }
    var disabledToast: String { t("Jaquettes SteamGridDB désactivées", "SteamGridDB artwork off") }
    var imagesLabel: String { t("Images", "Images") }
    var imagesOn: String { t("Grilles, héros, logos", "Covers, heroes, logos") }
    var imagesOff: String { t("Désactivées", "Off") }

    /// The value of the "Sunshine" row in the Options tab.
    func rowValue(managedBySunlight: Bool, keySuffix: String?) -> String {
        if managedBySunlight { return t("Géré par Sunlight", "Managed by Sunlight") }
        guard let keySuffix else { return t("SteamGridDB non configuré", "SteamGridDB not set up") }
        return "SteamGridDB · •••• \(keySuffix)"
    }
}
