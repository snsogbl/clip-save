import Foundation

final class Localization {
    static let shared = Localization()

    private var packs: [String: [String: Any]] = [:]
    private let packNames = ["zh-CN": "zhCN", "en-US": "enUS", "fr-FR": "frFR", "ar-SA": "arSA"]

    private init() {
        guard let url = Bundle.main.url(forResource: "Localization", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        for (lang, packName) in packNames {
            if let dict = json[packName] as? [String: Any] {
                packs[lang] = dict
            }
        }
    }

    private static let menuStrings: [String: [String: String]] = [
        "zh-CN": [
            "menu.display": "显示", "menu.showWindow": "显示窗口", "menu.list": "列表",
            "menu.favorite": "收藏", "menu.prev": "上一条", "menu.next": "下一条",
            "menu.search": "查找", "menu.copyCurrent": "复制当前项", "menu.deleteCurrent": "删除当前项",
            "menu.favoriteCurrent": "收藏当前项", "menu.runScript": "运行脚本",
            "menu.translateCurrent": "翻译", "menu.playCurrent": "播放"
        ],
        "en-US": [
            "menu.display": "View", "menu.showWindow": "Show Window", "menu.list": "List",
            "menu.favorite": "Favorites", "menu.prev": "Previous", "menu.next": "Next",
            "menu.search": "Search", "menu.copyCurrent": "Copy Current Item", "menu.deleteCurrent": "Delete Current Item",
            "menu.favoriteCurrent": "Favorite Current Item", "menu.runScript": "Run Script",
            "menu.translateCurrent": "Translate", "menu.playCurrent": "Play"
        ],
        "fr-FR": [
            "menu.display": "Affichage", "menu.showWindow": "Afficher la fenêtre", "menu.list": "Liste",
            "menu.favorite": "Favoris", "menu.prev": "Précédent", "menu.next": "Suivant",
            "menu.search": "Rechercher", "menu.copyCurrent": "Copier l'élément courant", "menu.deleteCurrent": "Supprimer l'élément courant",
            "menu.favoriteCurrent": "Ajouter l'élément courant aux favoris", "menu.runScript": "Exécuter le script",
            "menu.translateCurrent": "Traduire", "menu.playCurrent": "Lire"
        ],
        "ar-SA": [
            "menu.display": "عرض", "menu.showWindow": "إظهار النافذة", "menu.list": "القائمة",
            "menu.favorite": "المفضلة", "menu.prev": "السابق", "menu.next": "التالي",
            "menu.search": "بحث", "menu.copyCurrent": "نسخ العنصر الحالي", "menu.deleteCurrent": "حذف العنصر الحالي",
            "menu.favoriteCurrent": "إضافة العنصر الحالي للمفضلة", "menu.runScript": "تشغيل السكريبت",
            "menu.translateCurrent": "ترجمة", "menu.playCurrent": "تشغيل"
        ]
    ]

    private static let extraStrings: [String: [String: String]] = [
        "zh-CN": [
            "settings.systemShortcutConflict": "此快捷键与系统快捷键冲突，请选择其他组合",
            "settings.hotkeyUpdated": "快捷键已更新",
            "settings.autoStartDescMac": "登录 macOS 时自动启动剪存",
            "settings.autoStartNeedsApproval": "已添加到登录项，请在 系统设置 → 通用 → 登录项 中允许",
            "main.send": "发送"
        ],
        "en-US": [
            "settings.systemShortcutConflict": "This shortcut conflicts with a system shortcut. Please choose another combination.",
            "settings.hotkeyUpdated": "Shortcut updated",
            "settings.autoStartDescMac": "Launch ClipSave automatically when you log in",
            "settings.autoStartNeedsApproval": "Added to Login Items. Please allow it in System Settings → General → Login Items.",
            "main.send": "Send"
        ],
        "fr-FR": [
            "settings.systemShortcutConflict": "Ce raccourci est en conflit avec un raccourci système. Veuillez en choisir un autre.",
            "settings.hotkeyUpdated": "Raccourci mis à jour",
            "settings.autoStartDescMac": "Lancer ClipSave automatiquement à l’ouverture de session",
            "settings.autoStartNeedsApproval": "Ajouté aux éléments d’ouverture. Veuillez l’autoriser dans Réglages Système → Général → Éléments d’ouverture.",
            "main.send": "Envoyer"
        ],
        "ar-SA": [
            "settings.systemShortcutConflict": "هذا الاختصار يتعارض مع اختصار النظام. يرجى اختيار مجموعة أخرى.",
            "settings.hotkeyUpdated": "تم تحديث الاختصار",
            "settings.autoStartDescMac": "تشغيل ClipSave تلقائياً عند تسجيل الدخول إلى macOS",
            "settings.autoStartNeedsApproval": "تمت الإضافة إلى عناصر تسجيل الدخول. يرجى السماح به من إعدادات النظام ← عام ← عناصر تسجيل الدخول.",
            "main.send": "إرسال"
        ]
    ]

    func string(_ key: String, language: String, positional: [String] = [], named: [String: String] = [:]) -> String {
        var template: String
        if let value = lookup(key, in: packs[language]) {
            template = value
        } else if let value = lookup(key, in: packs["zh-CN"]) {
            template = value
        } else if let value = Self.menuStrings[language]?[key] {
            template = value
        } else if let value = Self.menuStrings["zh-CN"]?[key] {
            template = value
        } else if let value = Self.extraStrings[language]?[key] {
            template = value
        } else if let value = Self.extraStrings["zh-CN"]?[key] {
            template = value
        } else {
            template = key
        }
        for (index, value) in positional.enumerated() {
            template = template.replacingOccurrences(of: "{\(index)}", with: value)
        }
        for (name, value) in named {
            template = template.replacingOccurrences(of: "{\(name)}", with: value)
        }
        return template
    }

    private func lookup(_ key: String, in pack: [String: Any]?) -> String? {
        guard let pack else { return nil }
        let parts = key.split(separator: ".").map(String.init)
        var current: Any = pack
        for part in parts {
            guard let dict = current as? [String: Any], let next = dict[part] else { return nil }
            current = next
        }
        return current as? String
    }

    static let supportedLanguages = ["zh-CN", "en-US", "fr-FR", "ar-SA"]

    static func languageDisplayName(_ code: String) -> String {
        switch code {
        case "zh-CN": return "中文"
        case "en-US": return "English"
        case "fr-FR": return "Français"
        case "ar-SA": return "العربية"
        default: return code
        }
    }

    static var isRTL: Bool { false }
}
