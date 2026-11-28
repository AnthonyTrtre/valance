/// Un pas dans un menu relayé : la position de l'entrée et le titre que l'utilisateur a vu.
public struct PasMenu: Sendable, Equatable {
    public let indice: Int
    public let titre: String
    public init(indice: Int, titre: String) { self.indice = indice; self.titre = titre }
}

public enum CheminMenu {
    /// Entrée à presser dans le menu rouvert : celle de l'indice lu si son titre n'a pas changé, sinon la seule qui
    /// porte ce titre. nil si l'entrée a disparu ou devient ambiguë : mieux vaut ne rien faire que presser une autre
    /// entrée (le menu a pu changer entre la lecture et le choix).
    public static func resoudre(_ pas: PasMenu, titres: [String]) -> Int? {
        if titres.indices.contains(pas.indice), titres[pas.indice] == pas.titre { return pas.indice }
        let memes = titres.indices.filter { titres[$0] == pas.titre }
        return memes.count == 1 && !pas.titre.isEmpty ? memes[0] : nil
    }
}
