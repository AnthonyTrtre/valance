import Foundation
import Testing
@testable import ValanceCoeur

@Suite("Utilisation de Claude")
struct ClaudeTests {
    @Test func reponseDeClaudeCode() throws {
        let json = """
        {"type":"control_response","response":{"subtype":"success","request_id":"u1","response":{
          "subscription_type":"max","rate_limits_available":true,
          "rate_limits":{"five_hour":null,"seven_day":{"utilization":15,"resets_at":"2026-11-10T18:00:00.916316+00:00"}}}}}
        """
        let u = try #require(UtilisationClaude.lire(Data(json.utf8)))
        #expect(u.semaine == 15)
        #expect(u.restantSemaine == 85)
        #expect(u.cinqHeures == nil)
        #expect(abs((u.remiseSemaine?.timeIntervalSince1970 ?? 0) - 1794333600) < 1)   // 10/11/2026 18:00 UTC
        #expect(!u.bientotEpuise)
    }

    @Test func cinqHeuresEtSeuil() throws {
        let json = #"{"rate_limits":{"five_hour":{"utilization":40.5,"resets_at":"2026-11-05T12:00:00Z"},"seven_day":{"utilization":93}}}"#
        let u = try #require(UtilisationClaude.lire(Data(json.utf8)))
        #expect(u.cinqHeures == 40.5)
        #expect(u.restantSemaine == 7)
        #expect(u.bientotEpuise)
    }

    @Test func claudeCodeDeconnecte() {
        // Réponse réelle de Claude Code 2.1.296 sans connexion (2026-12-09).
        let deconnecte = """
        {"type":"control_response","response":{"subtype":"success","request_id":"usage","response":{
          "session":{"total_cost_usd":0},"subscription_type":null,"rate_limits_available":true,"rate_limits":null}}}
        """
        #expect(UtilisationClaude.lire(Data(deconnecte.utf8)) == nil)
        #expect(UtilisationClaude.estDeconnecte(Data(deconnecte.utf8)))
        // Une clé d'API (limites indisponibles) ou un compte connecté ne sont pas « déconnectés ».
        #expect(!UtilisationClaude.estDeconnecte(Data(#"{"rate_limits_available":false,"rate_limits":null}"#.utf8)))
        #expect(!UtilisationClaude.estDeconnecte(Data(#"{"subscription_type":"max","rate_limits":{"seven_day":{"utilization":14}}}"#.utf8)))
    }

    @Test func sansLimites() {
        #expect(UtilisationClaude.lire(Data(#"{"rate_limits_available":false,"rate_limits":null}"#.utf8)) == nil)
        #expect(UtilisationClaude.lire(Data("pas du json".utf8)) == nil)
    }
}
