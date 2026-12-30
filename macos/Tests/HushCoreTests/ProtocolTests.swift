import Foundation
import Testing
@testable import HushCore

@Suite struct ProtocolTests {
    func event(_ json: String) throws -> BackendEvent {
        let data = Data(json.utf8)
        let env = try Wire.decoder.decode(Wire.Envelope.self, from: data)
        return try Wire.event(try #require(env.event), line: data)
    }

    @Test func liveTextKeepsItsNewestWords() {
        let live = LiveText(text: "One two three.", tail: "Four five")
        #expect(live.suffix(40) == live)
        #expect(live.suffix(18) == LiveText(text: "…three.", tail: "Four five"))
        #expect(live.suffix(6) == LiveText(text: "", tail: "…five"))
    }

    @Test func decodesEvents() throws {
        #expect(try event(#"{"event":"level","data":{"value":0.25}}"#) == .level(0.25))
        #expect(try event(#"{"event":"locked","data":{}}"#) == .locked)
        #expect(try event(#"{"event":"partial","data":{"text":"Bonjour.","tail":"Ceci est"}}"#)
                == .partial(LiveText(text: "Bonjour.", tail: "Ceci est")))
        #expect(try event(#"{"event":"model_progress","data":{"id":"parakeet-v3","downloaded":10,"total":20}}"#)
                == .modelProgress(id: "parakeet-v3", downloaded: 10, total: 20))
        #expect(try event(#"{"event":"model_state","data":{"state":"none","id":null}}"#)
                == .modelState(state: "none", id: nil, message: nil))
        #expect(try event(#"{"event":"error","data":{"code":"no_model","message":"m"}}"#) == .error(code: "no_model", message: "m"))
        #expect(try event(#"{"event":"key_test","data":{"down":true,"actions":["lock"]}}"#) == .keyTest(down: true, actions: ["lock"]))
        #expect(try event(#"{"event":"key_test","data":{"down":null,"actions":["discard"]}}"#) == .keyTest(down: nil, actions: ["discard"]))
        #expect(try event(#"{"event":"something_new","data":{}}"#) == .unknown("something_new"))
    }

    @Test func decodesDictation() throws {
        let json = #"{"event":"transcribed","data":{"dictation":{"id":"a1","created_at":1764800000.5,"text":"Bonjour\nmonde","duration":1.5,"words":2,"model":"parakeet-v3","language":"auto","status":"ok","audio_path":null}}}"#
        guard case .transcribed(let d) = try event(json) else { Issue.record("wrong event"); return }
        #expect(d.id == "a1" && d.text == "Bonjour\nmonde" && d.words == 2 && d.audioPath == nil && !d.isDismissed)
    }

    @Test func settingsRoundTripKeepsNulls() throws {
        let json = #"{"active_model":null,"language":"auto","translate":false,"hotkey":"fn","double_tap_lock":true,"tap_max_ms":250,"double_tap_window_ms":300,"silence_threshold_db":-45,"device":null,"sounds":true,"show_overlay":true,"show_menu_bar_icon":true,"auto_paste":true,"trailing_space":true,"numbers_as_digits":true,"audio_retention_days":30,"onboarding_done":false}"#
        var s = try Wire.decoder.decode(HushSettings.self, from: Data(json.utf8))
        #expect(s.silenceThresholdDb == -45 && s.audioRetentionDays == 30)
        s.audioRetentionDays = nil
        let out = try JSONSerialization.jsonObject(with: Wire.encoder.encode(s)) as! [String: Any]
        #expect(out["audio_retention_days"] is NSNull && out["active_model"] is NSNull && out["device"] is NSNull)
        #expect(out["double_tap_window_ms"] as? Int == 300)
    }

    @Test func decodesDevicesAndStats() throws {
        let devices = try Wire.decoder.decode([AudioDevice].self, from: Data(#"[{"index":1,"name":"Mic","default":true}]"#.utf8))
        #expect(devices.first?.isDefault == true)
        let stats = try Wire.decoder.decode(Stats.self, from: Data(#"{"total_words":9,"words_per_minute":6,"streak_days":3,"words_this_week":7,"weeks":[{"week_start":"2026-11-30","words":7}]}"#.utf8))
        #expect(stats.weeks.first?.weekStart == "2026-11-30" && stats.wordsPerMinute == 6)
    }

    @Test func lineSplitterHandlesPartialChunks() {
        final class Box: @unchecked Sendable { var lines: [String] = [] }
        let box = Box()
        let s = LineSplitter { box.lines.append(String(decoding: $0, as: UTF8.self)) }
        s.feed(Data("{\"a\":1}\n{\"b\"".utf8))
        s.feed(Data(":2}\n\n".utf8))
        #expect(box.lines == [#"{"a":1}"#, #"{"b":2}"#])
    }
}
