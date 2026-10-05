import Foundation
import Testing
@testable import Eddy

actor MockAccountAPI: AccountAPI {
    var info = AccountInfo(userId: "u1", appleLinked: false)
    var meError: Error?
    var linkResult: Result<AccountInfo, Error> = .success(AccountInfo(userId: "u1", appleLinked: true))
    private(set) var linkedTokens: [String] = []

    func set(info: AccountInfo) { self.info = info }
    func set(meError: Error?) { self.meError = meError }
    func set(linkResult: Result<AccountInfo, Error>) { self.linkResult = linkResult }

    func me() async throws -> AccountInfo {
        if let meError { throw meError }
        return info
    }

    func linkApple(identityToken: String) async throws -> AccountInfo {
        linkedTokens.append(identityToken)
        return try linkResult.get()
    }
}

@MainActor
struct AppleLinkModelTests {
    @Test func showsTheLinkRowOnlyForAnUnlinkedAccountInABuildWithSignInWithApple() async {
        let api = MockAccountAPI()
        let model = AppleLinkModel(api: api, supportsSignInWithApple: true)
        #expect(model.showsLinkRow == false) // unknown until loaded
        await model.load()
        #expect(model.showsLinkRow)

        await api.set(info: AccountInfo(userId: "u1", appleLinked: true))
        await model.load()
        #expect(model.showsLinkRow == false)
    }

    @Test func freeSigningBuildsNeverShowTheLinkRow() async {
        let model = AppleLinkModel(api: MockAccountAPI(), supportsSignInWithApple: false)
        await model.load()
        #expect(model.showsLinkRow == false)
    }

    @Test func loadFailureKeepsTheRowHidden() async {
        let api = MockAccountAPI()
        await api.set(meError: APIError.transport("offline"))
        let model = AppleLinkModel(api: api, supportsSignInWithApple: true)
        await model.load()
        #expect(model.showsLinkRow == false)
        #expect(model.errorMessage == nil)
    }

    @Test func linkingSucceedsAndHidesTheRow() async {
        let api = MockAccountAPI()
        let model = AppleLinkModel(api: api, supportsSignInWithApple: true)
        await model.load()
        await model.link(identityToken: "jwt")
        #expect(await api.linkedTokens == ["jwt"])
        #expect(model.showsLinkRow == false)
        #expect(model.successMessage != nil)
        #expect(model.errorMessage == nil)
    }

    @Test func conflictSaysTheAppleIdBelongsToAnotherAccount() async {
        let api = MockAccountAPI()
        await api.set(linkResult: .failure(APIError.server(status: 409, code: "conflict", message: "x")))
        let model = AppleLinkModel(api: api, supportsSignInWithApple: true)
        await model.load()
        await model.link(identityToken: "jwt")
        #expect(model.errorMessage == AppleLinkModel.alreadyLinkedMessage)
        #expect(model.successMessage == nil)
        #expect(model.showsLinkRow)
    }

    @Test func otherFailuresAreReported() async {
        let api = MockAccountAPI()
        await api.set(linkResult: .failure(APIError.transport("offline")))
        let model = AppleLinkModel(api: api, supportsSignInWithApple: true)
        await model.load()
        await model.link(identityToken: "jwt")
        #expect(model.errorMessage?.isEmpty == false)
        #expect(model.errorMessage != AppleLinkModel.alreadyLinkedMessage)
    }

    @Test func liveClientCallsMeAndLink() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "A", refreshToken: "R", expiresIn: 900, userId: "0192a000-0000-7000-8000-00000000000a"))
        let session = MockURLProtocol.session { request, body in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer A")
            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/v1/me"):
                return (200, json(["user_id": "u1", "apple_linked": false]))
            case ("POST", "/v1/auth/apple/link"):
                let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: String]
                #expect(sent == ["identity_token": "jwt"])
                return (200, json(["user_id": "u1", "apple_linked": true]))
            default:
                Issue.record("unexpected \(request.httpMethod ?? "") \(request.url?.path ?? "")")
                return (404, Data())
            }
        }
        let client = APIClient(baseURL: URL(string: "http://localhost:8787")!, session: session, tokens: tokens)
        #expect(try await client.me() == AccountInfo(userId: "u1", appleLinked: false))
        #expect(try await client.linkApple(identityToken: "jwt").appleLinked)
    }
}
