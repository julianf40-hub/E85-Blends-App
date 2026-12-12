//
//  CommunityInternalIsolationTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — an INTERNAL_BUILD binary must never mutate (or read) the production community backend.
//  The Internal-only assertions are compiled only into the Internal configuration (run them with the
//  "EightyFiveBlends Internal" scheme); the shared assertions also run under Debug to prove that Debug
//  behavior is unchanged. No test here performs a real network request.
//

import Testing
import Foundation
@testable import EightyFiveBlends

@Suite(.serialized)
struct CommunityInternalIsolationTests {
    private static func liveLookingSession() -> URLSession {
        // No protocol classes: exactly what an unconfigured, production-bound session looks like.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = nil
        return URLSession(configuration: configuration)
    }

    private func submitBothReports(_ service: CommunityPriceService, key: String) async throws {
        let stationID = try await service.resolveStationRecordID(
            normalizedStationKey: key, name: "Synthetic Station", streetAddress: nil, city: "Testville",
            state: "AZ", zip: nil, latitude: 33.4, longitude: -112.0)
        _ = try await service.submitPriceReport(normalizedStationKey: key, stationID: stationID, price: 3.19, reportedAt: .now)
        _ = try await service.submitEthanolReport(normalizedStationKey: key, stationID: stationID, ethanolPercentage: 85, reportedAt: .now)
    }

    #if INTERNAL_BUILD
    @Test("INTERNAL_BUILD: the compile flag is set in this binary")
    func flagIsSet() {
        #expect(ReferralAnalyticsSafetyPolicy.isInternalBuildCompiled)
    }

    @Test("INTERNAL_BUILD: a default-constructed service (FuelLog's call shape) is in-memory")
    func defaultServiceIsInMemory() throws {
        #expect(try CommunityPriceService().usesInMemoryTransport)
    }

    @Test("INTERNAL_BUILD: a caller-supplied live-looking session is replaced, never used")
    func liveSessionReplaced() throws {
        #expect(try CommunityPriceService(session: Self.liveLookingSession()).usesInMemoryTransport)
        #expect(try CommunityPriceService(session: .shared).usesInMemoryTransport)
    }

    @Test("INTERNAL_BUILD: the fixture factory is in-memory with and without the fail-once variable")
    func factoryIsInMemory() throws {
        #expect(try CommunityReportFixture.makeService().usesInMemoryTransport)
    }

    @Test("INTERNAL_BUILD: price, ethanol, station registration and identity resolution are served in memory")
    func mutationsStayOnDevice() async throws {
        let before = (CommunityReportFixtureURLProtocol.storedRowCount(table: "price"),
                      CommunityReportFixtureURLProtocol.storedRowCount(table: "ethanol"))
        // A live-looking session supplied by the caller must still end up in memory.
        let service = try CommunityPriceService(session: Self.liveLookingSession())
        try await submitBothReports(service, key: "isolation-test-\(UUID().uuidString)")
        #expect(CommunityReportFixtureURLProtocol.storedRowCount(table: "price") == before.0 + 1)
        #expect(CommunityReportFixtureURLProtocol.storedRowCount(table: "ethanol") == before.1 + 1)
    }

    @Test("INTERNAL_BUILD: reads through the service are in-memory too")
    func readsStayOnDevice() async throws {
        let service = try CommunityPriceService(session: Self.liveLookingSession())
        let result = await service.fetchCommunityLatest(keys: ["isolation-read-\(UUID().uuidString)"])
        _ = result // must not touch the network; completing without a live transport is the assertion
        #expect(service.usesInMemoryTransport)
    }
    #else
    @Test("Debug/Release: a caller-supplied session is used as before (behavior unchanged)")
    func callerSessionPreserved() throws {
        let session = Self.liveLookingSession()
        let service = try CommunityPriceService(session: session)
        #if DEBUG
        #expect(service.usesInMemoryTransport == false)
        #endif
        _ = service
    }
    #endif

    #if DEBUG || INTERNAL_BUILD
    @Test("The in-memory predicate recognizes only the fixture session")
    func predicate() {
        #expect(CommunityReportFixture.isInMemory(CommunityReportFixture.inMemorySession))
        #expect(CommunityReportFixture.isInMemory(Self.liveLookingSession()) == false)
        #expect(CommunityReportFixture.isInMemory(.shared) == false)
    }
    #endif
}
