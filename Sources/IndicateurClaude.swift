import AppKit
import Security
import SocleCore
import ValanceCoeur

/// Icône « Claude » : la part restante de la limite hebdomadaire de Claude, relue toutes les 10 minutes.
/// Valance ne touche à aucun jeton : il lance Claude Code (s'il est installé et connecté) en mode SDK et lui pose la
/// demande `get_usage`, sans message au modèle. C'est Claude Code qui contacte Anthropic, avec sa propre connexion.
@MainActor
final class IndicateurClaude: NSObject, NSMenuDelegate {
    /// Nom d'enregistrement de la position : ne jamais le changer.
    static let nom = "valance.claude"

    private let item: NSStatusItem
    private var tache: Task<Void, Never>?
    private var derniere: UtilisationClaude?
    private var releveA: Date?
    private var erreur: String?
    /// Claude Code installé mais pas connecté à un compte : le menu propose de se connecter.
    private var deconnecte = false
    private var attenteConnexion: Task<Void, Never>?
    private var enCours = false
    var surReglages: (() -> Void)?

    override init() {
        // Au premier lancement, à droite de la flèche (positions comptées depuis le bord droit), donc visible.
        let d = UserDefaults.standard, cle = "NSStatusItem Preferred Position \(Self.nom)"
        if d.object(forKey: cle) == nil, let fleche = d.object(forKey: "NSStatusItem Preferred Position \(BarreStatut.nomFleche)") as? Double {
            d.set(max(0, fleche - 2), forKey: cle)
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = Self.nom
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        afficher()
        tache = Task { [weak self] in
            while !Task.isCancelled {
                await self?.relire()
                try? await Task.sleep(for: .seconds(600))
            }
        }
    }

    /// Version courte (« 71% », sans espaces) quand la place manque sous l'encoche.
    var compact = false { didSet { if compact != oldValue { afficher() } } }

    /// Éteint : largeur nulle, pas `isVisible` ni retrait, qui font oublier sa place à AppKit (macOS 26).
    var visible = true {
        didSet {
            item.length = visible ? NSStatusItem.variableLength : 0
            if visible { afficher() } else { item.button?.attributedTitle = NSAttributedString() }
        }
    }

    func retirer() {
        tache?.cancel()
        NSStatusBar.system.removeStatusItem(item)
    }

    func relire() async {
        guard !enCours else { return }
        enCours = true
        let resultat = await Task.detached(priority: .utility) { LecteurClaudeCode.utilisation() }.value
        enCours = false
        switch resultat {
        case .success(let u): derniere = u; erreur = nil; deconnecte = false; releveA = Date()
        case .failure(let e): erreur = e.message; deconnecte = e.deconnecte
        }
        afficher()
    }

    private func afficher() {
        guard visible, let b = item.button else { return }
        let image = NSImage(systemSymbolName: "sparkle", accessibilityDescription: "Claude")?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        image?.isTemplate = true
        b.image = image
        b.imagePosition = .imageLeading
        let texte: String, couleur: NSColor
        if let u = derniere {
            texte = compact ? "\(Int(u.restantSemaine.rounded()))%" : " \(Int(u.restantSemaine.rounded())) %"
            couleur = u.restantSemaine < 5 ? .systemRed : (u.bientotEpuise ? .systemOrange : .labelColor)
        } else {
            texte = " —"
            couleur = .secondaryLabelColor
        }
        b.attributedTitle = NSAttributedString(string: texte, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize - 1, weight: .regular),
            .foregroundColor: erreur != nil && derniere != nil ? NSColor.secondaryLabelColor : couleur,
        ])
        b.toolTip = derniere.map { "Claude : \(Int($0.restantSemaine.rounded())) % restants cette semaine" + Self.remise($0.remiseSemaine) }
            ?? erreur ?? "Claude : lecture en cours…"
        b.setAccessibilityLabel(b.toolTip)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if releveA.map({ Date().timeIntervalSince($0) > 120 }) ?? true { Task { await relire() } }
        menu.removeAllItems()
        if let u = derniere {
            menu.addItem(ligne("Semaine : \(Int(u.restantSemaine.rounded())) % restants (\(Int(u.semaine.rounded())) % utilisés)"))
            if let r = u.remiseSemaine { menu.addItem(ligne("Remise à zéro : \(Self.date(r))")) }
            if let c = u.cinqHeures {
                menu.addItem(ligne("5 heures : \(Int((100 - c).rounded())) % restants" + Self.remise(u.remiseCinqHeures)))
            }
            if let t = releveA {
                menu.addItem(ligne("Relevé à \(t.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(Locale(identifier: "fr_FR"))))"))
            }
        }
        if let e = erreur { menu.addItem(ligne(e)) }
        if deconnecte { menu.addItem(cible("Se connecter à Claude…", #selector(seConnecter))) }
        menu.addItem(.separator())
        menu.addItem(cible("Actualiser", #selector(actualiser)))
        menu.addItem(cible("Ouvrir l'utilisation sur claude.ai…", #selector(ouvrirClaude)))
        menu.addItem(cible("Réglages de Valance…", #selector(ouvrirReglages)))
    }

    private static func remise(_ d: Date?) -> String { d.map { " (remise \(date($0)))" } ?? "" }

    private static func date(_ d: Date) -> String {
        d.formatted(Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()
            .locale(Locale(identifier: "fr_FR")))
    }

    private func ligne(_ titre: String) -> NSMenuItem { NSMenuItem(title: titre, action: nil, keyEquivalent: "") }

    private func cible(_ titre: String, _ action: Selector) -> NSMenuItem {
        let m = NSMenuItem(title: titre, action: action, keyEquivalent: "")
        m.target = self
        return m
    }

    @objc private func actualiser() { Task { await relire() } }
    @objc private func seConnecter() { connecter() }

    /// Ouvre la connexion de Claude Code dans le Terminal, puis relit toutes les 15 s pendant 5 minutes, jusqu'à ce que
    /// le pourcentage revienne.
    func connecter() {
        if let e = LecteurClaudeCode.ouvrirConnexion() { erreur = e.message; afficher(); return }
        attenteConnexion?.cancel()
        attenteConnexion = Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .seconds(15))
                guard let self, !Task.isCancelled else { return }
                await self.relire()
                if !self.deconnecte, self.derniere != nil { return }
            }
        }
    }
    @objc private func ouvrirClaude() {
        if let u = URL(string: "https://claude.ai/settings/usage") { NSWorkspace.shared.open(u) }
    }
    @objc private func ouvrirReglages() { surReglages?() }
}

struct ErreurClaude: Error {
    let message: String
    /// Claude Code répond mais n'est connecté à aucun compte.
    var deconnecte = false
}

/// Lance Claude Code en mode SDK (`-p`, entrées et sorties JSON), envoie `initialize` puis `get_usage`, lit la réponse
/// et l'arrête. Hors de l'acteur principal ; 30 s au plus.
enum LecteurClaudeCode {
    static func executable() -> URL? {
        let maison = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(maison)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(maison)/.claude/local/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() }
    }

    /// Équipe Anthropic qui signe Claude Code. Le programme lancé hérite des autorisations de Valance (Accessibilité,
    /// Enregistrement de l'écran) : on n'exécute qu'un binaire dont la signature Apple désigne cette équipe.
    static let equipeAnthropic = "Q6L2SF6YDW"

    static func signatureValide(_ url: URL) -> Bool {
        var code: SecStaticCode?
        var exigence: SecRequirement?
        let texte = "anchor apple generic and certificate leaf[subject.OU] = \"\(equipeAnthropic)\""
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(texte as CFString, [], &exigence) == errSecSuccess, let exigence else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), exigence) == errSecSuccess
    }

    /// Connexion de Claude Code (`claude auth login`) dans une fenêtre du Terminal, pour que l'utilisateur la voie et
    /// puisse y coller le code si la page le demande. Seul un Claude Code signé par Anthropic est lancé ; la connexion
    /// elle-même se fait dans le navigateur, sur le site d'Anthropic : Valance ne voit ni mot de passe ni jeton.
    static func ouvrirConnexion() -> ErreurClaude? {
        guard let exe = executable() else {
            return ErreurClaude(message: "Claude Code introuvable : installez-le pour voir l'utilisation de Claude.")
        }
        guard signatureValide(exe) else {
            return ErreurClaude(message: "Claude Code trouvé, mais sa signature n'est pas celle d'Anthropic : Valance ne le lance pas.")
        }
        let chemin = exe.path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
            #!/bin/zsh
            clear
            echo "Connexion de Claude Code pour Valance : validez dans le navigateur qui s'ouvre."
            echo
            '\(chemin)' auth login
            echo
            echo "Terminé : Valance va relire votre utilisation. Vous pouvez fermer cette fenêtre."
            """
        let fichier = FileManager.default.temporaryDirectory.appendingPathComponent("valance-connexion-claude.command")
        do {
            try script.write(to: fichier, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fichier.path)
        } catch {
            return ErreurClaude(message: "Impossible de préparer la connexion : \(error.localizedDescription)")
        }
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            return ErreurClaude(message: "Terminal introuvable : lancez « claude auth login » vous-même.")
        }
        NSWorkspace.shared.open([fichier], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
        return nil
    }

    static func utilisation() -> Result<UtilisationClaude, ErreurClaude> {
        guard let exe = executable() else {
            return .failure(ErreurClaude(message: "Claude Code introuvable : installez-le pour voir l'utilisation de Claude."))
        }
        guard signatureValide(exe) else {
            return .failure(ErreurClaude(message: "Claude Code trouvé, mais sa signature n'est pas celle d'Anthropic : Valance ne le lance pas."))
        }
        let p = Process()
        p.executableURL = exe
        // Ni serveurs MCP, ni réglages (donc ni hooks) : seul le relevé d'utilisation est demandé. Environnement réduit.
        p.arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                       "--strict-mcp-config", "--setting-sources", ""]
        p.environment = ["HOME": FileManager.default.homeDirectoryForCurrentUser.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        let entree = Pipe(), sortie = Pipe()
        p.standardInput = entree
        p.standardOutput = sortie
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch {
            return .failure(ErreurClaude(message: "Claude Code ne démarre pas : \(error.localizedDescription)"))
        }
        let demandes = [#"{"type":"control_request","request_id":"init","request":{"subtype":"initialize"}}"#,
                        #"{"type":"control_request","request_id":"usage","request":{"subtype":"get_usage"}}"#]
        try? entree.fileHandleForWriting.write(contentsOf: Data((demandes.joined(separator: "\n") + "\n").utf8))
        let echeance = DispatchTime.now() + 30
        let numero = p.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: echeance) { if p.isRunning { p.terminate() } }
        // SIGTERM ignoré : SIGKILL, pour que la sortie se ferme et que la lecture ci-dessous rende la main.
        DispatchQueue.global().asyncAfter(deadline: echeance + 3) { if p.isRunning { kill(numero, SIGKILL) } }
        defer {
            if p.isRunning { p.terminate() }
            try? entree.fileHandleForWriting.close()
        }
        var tampon = Data()
        let lecture = sortie.fileHandleForReading
        while true {
            let morceau = lecture.availableData
            if morceau.isEmpty { break }
            tampon.append(morceau)
            while let fin = tampon.firstIndex(of: 0x0A) {
                let ligne = Data(tampon[..<fin])
                tampon.removeSubrange(...fin)
                guard let o = (try? JSONSerialization.jsonObject(with: ligne)) as? [String: Any],
                      o["type"] as? String == "control_response",
                      let r = o["response"] as? [String: Any], r["request_id"] as? String == "usage" else { continue }
                let horsConnexion = ErreurClaude(message: "Claude Code n'est connecté à aucun compte Claude.", deconnecte: true)
                if r["subtype"] as? String != "success" || UtilisationClaude.estDeconnecte(Data(ligne)) {
                    return .failure(horsConnexion)
                }
                return UtilisationClaude.lire(Data(ligne)).map { .success($0) }
                    ?? .failure(ErreurClaude(message: "Pas de limite hebdomadaire pour ce compte (clé d'API ?)."))
            }
        }
        return .failure(ErreurClaude(message: "Claude Code n'a pas répondu."))
    }
}
