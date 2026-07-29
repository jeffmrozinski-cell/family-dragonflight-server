#include "tc_catch2.h"

#include "WowTestProtocol.h"

TEST_CASE("WowTest request parsing and protocol helpers", "[WowTest]")
{
    SECTION("valid get-state request parses")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"state-1","operation":"character.get-state","target":{"characterGuid":123}})");
        REQUIRE(result.Success);
        REQUIRE(result.Value.SchemaVersion == 1);
        REQUIRE(result.Value.RequestId == "state-1");
        REQUIRE(result.Value.Operation == "character.get-state");
        REQUIRE(result.Value.Target.has_value());
        REQUIRE(result.Value.Target->CharacterGuid == 123);
    }

    SECTION("missing target fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"state-1","operation":"character.get-state"})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("target not object fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"state-1","operation":"character.get-state","target":1})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("missing characterGuid fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"state-1","operation":"character.get-state","target":{}})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("zero characterGuid fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"state-1","operation":"character.get-state","target":{"characterGuid":0}})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("negative characterGuid fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"state-1","operation":"character.get-state","target":{"characterGuid":-1}})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("wrong characterGuid type fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"state-1","operation":"character.get-state","target":{"characterGuid":"123"}})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("unknown target field fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"state-1","operation":"character.get-state","target":{"characterGuid":123,"extra":1}})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("unknown top-level field fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"state-1","operation":"character.get-state","target":{"characterGuid":123},"extra":1})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("health request rejects target")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"health-1","operation":"health","target":{"characterGuid":123}})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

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
        REQUIRE(result.ErrorCode == WowTest::UnsupportedSchemaVersionErrorCode);
    }

    SECTION("unknown operation fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"abc","operation":"ping"})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::UnknownOperationErrorCode);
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

    SECTION("state success response serializes copied state")
    {
        WowTest::Request request;
        request.SchemaVersion = 1;
        request.RequestId = "state-1";
        request.Operation = "character.get-state";

        WowTest::CharacterState state;
        state.CharacterGuid = 123;
        state.CharacterName = "Dad";
        state.MapId = 0;
        state.InstanceId = 0;
        state.X = 1.0f;
        state.Y = 2.0f;
        state.Z = 3.0f;
        state.Orientation = 0.5f;

        std::string response = WowTest::BuildCharacterStateSuccessResponse(request, state);
        REQUIRE(response.find("state-1") != std::string::npos);
        REQUIRE(response.find("character.get-state") != std::string::npos);
        REQUIRE(response.find("Dad") != std::string::npos);
        REQUIRE(response.find("\"guid\":123") != std::string::npos);
        REQUIRE(response.find("\"map\":0") != std::string::npos);
        REQUIRE(response.find("\"x\":1") != std::string::npos);
        REQUIRE(response.find("\"orientation\":0.5") != std::string::npos);
    }

    SECTION("new stable errors serialize")
    {
        std::string targetNotAllowed = WowTest::BuildErrorResponse(std::string("req-123"), std::string("character.get-state"), WowTest::TargetNotAllowedErrorCode, "The requested character is not allowed for WowTest state access.");
        std::string characterUnavailable = WowTest::BuildErrorResponse(std::string("req-123"), std::string("character.get-state"), WowTest::CharacterSessionUnavailableErrorCode, "The configured character is not available in world.");
        std::string timeout = WowTest::BuildErrorResponse(std::string("req-123"), std::string("character.get-state"), WowTest::WorldDispatchTimeoutErrorCode, "WowTest request timed out waiting for world thread execution.");
        std::string internal = WowTest::BuildErrorResponse(std::string("req-123"), std::string("character.get-state"), WowTest::InternalErrorCode, "WowTest failed while resolving live character state.");

        REQUIRE(targetNotAllowed.find(WowTest::TargetNotAllowedErrorCode.data()) != std::string::npos);
        REQUIRE(characterUnavailable.find(WowTest::CharacterSessionUnavailableErrorCode.data()) != std::string::npos);
        REQUIRE(timeout.find(WowTest::WorldDispatchTimeoutErrorCode.data()) != std::string::npos);
        REQUIRE(internal.find(WowTest::InternalErrorCode.data()) != std::string::npos);
        REQUIRE(targetNotAllowed.find("secret-token") == std::string::npos);
    }

    SECTION("allowlist helper rejects zero and mismatch")
    {
        WowTest::DispatchResult zero = WowTest::ValidateCharacterGetStateTarget(0, 123);
        WowTest::DispatchResult mismatch = WowTest::ValidateCharacterGetStateTarget(123, 456);
        WowTest::DispatchResult match = WowTest::ValidateCharacterGetStateTarget(123, 123);

        REQUIRE_FALSE(zero.Success);
        REQUIRE(zero.ErrorCode == WowTest::TargetNotAllowedErrorCode);
        REQUIRE_FALSE(mismatch.Success);
        REQUIRE(mismatch.ErrorCode == WowTest::TargetNotAllowedErrorCode);
        REQUIRE(match.Success);
    }
}
