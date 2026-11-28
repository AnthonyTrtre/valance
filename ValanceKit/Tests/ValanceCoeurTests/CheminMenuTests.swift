import Testing
@testable import ValanceCoeur

@Suite("Menu relayé : l'entrée pressée est celle qu'on a vue")
struct CheminMenuTests {
    @Test func memeIndiceMemeTitre() {
        #expect(CheminMenu.resoudre(PasMenu(indice: 1, titre: "Réglages…"), titres: ["À propos", "Réglages…", "Quitter"]) == 1)
    }
    @Test func ligneInseree() {
        // Une ligne apparue au-dessus : on retrouve l'entrée par son titre, pas « Quitter ».
        #expect(CheminMenu.resoudre(PasMenu(indice: 1, titre: "Réglages…"), titres: ["Nouvel appareil", "À propos", "Réglages…", "Quitter"]) == 2)
    }
    @Test func entreeDisparueOuAmbigue() {
        #expect(CheminMenu.resoudre(PasMenu(indice: 1, titre: "Réglages…"), titres: ["À propos", "Quitter"]) == nil)
        #expect(CheminMenu.resoudre(PasMenu(indice: 0, titre: "Ouvrir"), titres: ["Fermer", "Ouvrir", "Ouvrir"]) == nil)
        #expect(CheminMenu.resoudre(PasMenu(indice: 5, titre: ""), titres: ["", ""]) == nil)
    }
}
