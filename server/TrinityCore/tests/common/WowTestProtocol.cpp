#include "tc_catch2.h"

#include "WowTestProtocol.h"

TEST_CASE("WowTest request parsing and protocol helpers", "[WowTest]")
{
    SECTION("valid health request parses")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"abc","operation":"health"})");
        REQUIRE(result.Success);
        REQUIRE(result.Value.SchemaVersion == 1);
        REQUIRE(result.Value.RequestId == "abc");
        REQUIRE(result.Value.Operation == "health");
    }

    SECTION("malformed JSON fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"abc","operation":"health")");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == "malformed-json");
    }

    SECTION("missing required field fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"operation":"health","extra":"x"})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == "invalid-request");
    }

    SECTION("wrong field type fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":"1","requestId":"abc","operation":"health"})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == "invalid-request");
    }

    SECTION("unknown field fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"abc","operation":"health","extra":1})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == "invalid-request");
    }

    SECTION("unsupported schema version fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":2,"requestId":"abc","operation":"health"})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == "unsupported-schema-version");
    }

    SECTION("unknown operation fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"abc","operation":"ping"})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == "unknown-operation");
    }

    SECTION("bearer-token parsing succeeds only for exact valid form")
    {
        REQUIRE(WowTest::ExtractBearerToken("Bearer token").has_value());
        REQUIRE(WowTest::ExtractBearerToken("Bearer token").value() == "token");
        REQUIRE_FALSE(WowTest::ExtractBearerToken("Bearer ").has_value());
        REQUIRE_FALSE(WowTest::ExtractBearerToken("Bearer  token").has_value());
        REQUIRE_FALSE(WowTest::ExtractBearerToken("bearer token").has_value());
        REQUIRE_FALSE(WowTest::ExtractBearerToken("Bearer token extra").has_value());
    }

    SECTION("success response preserves requestId")
    {
        WowTest::Request request;
        request.SchemaVersion = 1;
        request.RequestId = "req-123";
        request.Operation = "health";

        std::string response = WowTest::BuildHealthSuccessResponse(request);
        REQUIRE(response.find("req-123") != std::string::npos);
        REQUIRE(response.find("\"operation\":\"health\"") != std::string::npos);
        REQUIRE(response.find("\"status\":\"success\"") != std::string::npos);
    }

    SECTION("errors do not expose the configured token")
    {
        std::string response = WowTest::BuildErrorResponse(std::string("req-123"), std::string("health"), "invalid-authentication", "Authorization must be exactly Bearer <configured token>.");
        REQUIRE(response.find("configured token") != std::string::npos);
        REQUIRE(response.find("secret-token") == std::string::npos);
    }
}
