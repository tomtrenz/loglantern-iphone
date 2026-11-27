import Foundation
import SwiftData
import Testing
@testable import LogLantern

@Suite("Splunk request helpers")
struct SplunkRequestTests {
    @Test("SPL gets a leading search command only when needed", arguments: [
        ("index=main | head 5", "search index=main | head 5"),
        ("  search index=main  ", "search index=main"),
        ("| tstats count where index=*", "| tstats count where index=*"),
    ])
    func normalizesSPL(input: String, expected: String) {
        #expect(SPL.normalized(input) == expected)
    }

    @Test func serverAddressDefaults() throws {
        #expect(try ServerAddress.parse("splunk1.example.com").absoluteString == "https://splunk1.example.com:8089")
        #expect(try ServerAddress.parse("https://splunk1.example.com:8089/").absoluteString == "https://splunk1.example.com:8089")
        #expect(try ServerAddress.parse("http://10.0.0.5:9089").absoluteString == "http://10.0.0.5:9089")
        #expect(throws: SplunkError.invalidServer) { try ServerAddress.parse("   ") }
        #expect(throws: SplunkError.invalidServer) { try ServerAddress.parse("ftp://host") }
    }

    @Test func formEncodingEscapesSPLOperators() {
        let body = SplunkRequest.formEncode([("search", "a=1 + b | stats count&x")])
        #expect(String(decoding: body, as: UTF8.self) == "search=a%3D1%20%2B%20b%20%7C%20stats%20count%26x")
    }

    @Test func jwtExpiry() {
        let payload = Data(#"{"sub":"admin","exp":1800000000}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
        let token = "eyJhbGciOiJIUzI1NiJ9.\(payload).signature"
        #expect(JWT.expiry(of: token) == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(JWT.expiry(of: "not-a-jwt") == nil)
    }
}

@Suite("Splunk JSON decoding")
struct SplunkDecodingTests {
    @Test func decodesTokenResponse() throws {
        let json = #"{"entry":[{"name":"tokens","content":{"id":"abc","token":"eyJ.x.y"}}]}"#
        let feed = try JSONDecoder().decode(SplunkFeed<SplunkTokenContent>.self, from: Data(json.utf8))
        #expect(feed.entry.first?.content?.token == "eyJ.x.y")
    }

    @Test func decodesJobStatus() throws {
        let json = #"{"entry":[{"name":"x","content":{"isDone":true,"isFailed":false,"dispatchState":"DONE","doneProgress":1,"resultCount":12}}]}"#
        let status = try #require(try JSONDecoder().decode(SplunkFeed<SplunkJobStatus>.self, from: Data(json.utf8)).entry.first?.content)
        #expect(status.isDone)
        #expect(!status.isFailed)
        #expect(status.resultCount == 12)
    }

    @Test func decodesResultsWithMultivalueAndHiddenFields() throws {
        let json = """
        {"preview":false,"fields":[{"name":"_bkt"},{"name":"_raw"},{"name":"_time"},{"name":"host"},{"name":"tags"}],
         "results":[{"_bkt":"main~1","_raw":"hello","_time":"2026-11-27T12:00:00.000+01:00","host":"web1","tags":["a","b"]}],
         "messages":[]}
        """
        let result = SearchResult(response: try JSONDecoder().decode(SplunkResultsResponse.self, from: Data(json.utf8)))
        #expect(result.fields == ["_time", "host", "tags", "_raw"])
        #expect(result.allFields.count == 5)
        #expect(result.rows.first?.values["tags"] == "a, b")
    }

    @Test func decodesErrorMessages() throws {
        let json = #"{"messages":[{"type":"ERROR","text":"Unknown search command 'foo'."}]}"#
        let response = try JSONDecoder().decode(SplunkMessagesResponse.self, from: Data(json.utf8))
        #expect(response.messages?.first?.text == "Unknown search command 'foo'.")
    }
}

@Suite("Chart data")
struct ChartDataTests {
    private func result(fields: [String], rows: [[String: String]]) -> SearchResult {
        let json = try! JSONSerialization.data(withJSONObject: [
            "fields": fields.map { ["name": $0] },
            "results": rows,
        ])
        return SearchResult(response: try! JSONDecoder().decode(SplunkResultsResponse.self, from: json))
    }

    @Test func statsCountBecomesSortedSlices() throws {
        let r = result(fields: ["sourcetype", "count"], rows: [
            ["sourcetype": "splunkd", "count": "10"],
            ["sourcetype": "access", "count": "30"],
        ])
        let slices = try #require(ChartData.slices(from: r))
        #expect(slices.map(\.label) == ["access", "splunkd"])
        #expect(slices.map(\.value) == [30, 10])
        #expect(ChartData.timeSeries(from: r) == nil)
    }

    @Test func manySlicesCollapseIntoOther() throws {
        let rows = (1...12).map { ["host": "h\($0)", "count": "\($0)"] }
        let slices = try #require(ChartData.slices(from: result(fields: ["host", "count"], rows: rows)))
        #expect(slices.count == ChartData.maxSlices)
        #expect(slices.reduce(0) { $0 + $1.value } == 78)
    }

    @Test func timechartBecomesSeries() throws {
        let r = result(fields: ["_time", "splunkd", "access", "_span"], rows: [
            ["_time": "2026-11-27T12:00:00.000+01:00", "splunkd": "5", "access": "1", "_span": "3600"],
            ["_time": "2026-11-27T13:00:00.000+01:00", "splunkd": "7", "access": "2", "_span": "3600"],
        ])
        let points = try #require(ChartData.timeSeries(from: r))
        #expect(points.count == 4)
        #expect(Set(points.map(\.series)) == ["splunkd", "access"])
        #expect(points.first?.date == Date(timeIntervalSince1970: 1_795_777_200))
    }

    @Test func rawEventsAreNotChartable() {
        let r = result(fields: ["_time", "_raw", "host"], rows: [["_time": "x", "_raw": "y", "host": "z"]])
        #expect(!ChartData.isChartable(r))
    }
}

@Suite("Siri summary")
struct ResultSummaryTests {
    @Test func mentionsOnlyTopValues() throws {
        let json = try JSONSerialization.data(withJSONObject: [
            "fields": [["name": "host"], ["name": "count"]],
            "results": [
                ["host": "alpha", "count": "40"], ["host": "beta", "count": "30"],
                ["host": "gamma", "count": "20"], ["host": "delta", "count": "10"],
            ],
        ])
        let result = SearchResult(response: try JSONDecoder().decode(SplunkResultsResponse.self, from: json))
        let text = ResultSummary.spoken(name: "Hosts", result: result)
        #expect(text.hasPrefix("Hosts: 4 "))
        #expect(text.contains("alpha") && text.contains("beta") && text.contains("gamma"))
        #expect(!text.contains("delta"))
    }
}

@Suite("Siri entities")
struct SavedQueryEntityTests {
    @Test func entityIdIsStable() throws {
        let container = try ModelContainer(
            for: SavedQuery.self, QueryHistoryEntry.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let query = SavedQuery(name: "Errors", spl: "index=_internal log_level=ERROR", timeRange: .lastHour)
        context.insert(query)
        try context.save()

        let first = SavedQueryEntity(query)
        let second = SavedQueryEntity(query)
        #expect(first.id == second.id)
        #expect(first.timeRange == .lastHour)
    }
}
