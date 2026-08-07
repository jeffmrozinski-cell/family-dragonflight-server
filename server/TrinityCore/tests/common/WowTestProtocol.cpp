#include "tc_catch2.h"

#include "WowTestProtocol.h"

TEST_CASE("WowTest request parsing and protocol helpers", "[WowTest]")
{
    SECTION("valid move request parses")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"move-1","operation":"character.move","target":{"characterGuid":123},"destination":{"map":0,"x":1.0,"y":2.0,"z":3.0,"orientation":0.5}})");
        REQUIRE(result.Success);
        REQUIRE(result.Value.Operation == WowTest::CharacterMoveOperation);
        REQUIRE(result.Value.Target.has_value());
        REQUIRE(result.Value.Target->CharacterGuid == 123);
        REQUIRE(result.Value.Destination.has_value());
        REQUIRE(result.Value.Destination->MapId == 0);
        REQUIRE(result.Value.Destination->X == Approx(1.0f));
        REQUIRE(result.Value.Destination->Orientation == Approx(0.5f));
    }

    SECTION("move request missing destination fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"move-1","operation":"character.move","target":{"characterGuid":123}})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("move request destination not object fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"move-1","operation":"character.move","target":{"characterGuid":123},"destination":1})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("move request missing destination field fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"move-1","operation":"character.move","target":{"characterGuid":123},"destination":{"map":0,"x":1.0,"y":2.0,"z":3.0}})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("move request wrong destination types fail")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"move-1","operation":"character.move","target":{"characterGuid":123},"destination":{"map":"0","x":1.0,"y":2.0,"z":3.0,"orientation":0.5}})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("move request rejects destination values that overflow finite float range")
    {
        WowTest::ParseResult xOverflow = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"move-1","operation":"character.move","target":{"characterGuid":123},"destination":{"map":0,"x":1e39,"y":2.0,"z":3.0,"orientation":0.5}})");
        WowTest::ParseResult orientationOverflow = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"move-1","operation":"character.move","target":{"characterGuid":123},"destination":{"map":0,"x":1.0,"y":2.0,"z":3.0,"orientation":1e39}})");
        REQUIRE_FALSE(xOverflow.Success);
        REQUIRE(xOverflow.ErrorCode == WowTest::InvalidRequestErrorCode);
        REQUIRE_FALSE(orientationOverflow.Success);
        REQUIRE(orientationOverflow.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("move request unknown destination field fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"move-1","operation":"character.move","target":{"characterGuid":123},"destination":{"map":0,"x":1.0,"y":2.0,"z":3.0,"orientation":0.5,"extra":1}})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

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

    SECTION("valid pet-battle get-state request parses")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"pb-1","operation":"pet-battle.get-state","target":{"characterGuid":123}})");
        REQUIRE(result.Success);
        REQUIRE(result.Value.SchemaVersion == 1);
        REQUIRE(result.Value.RequestId == "pb-1");
        REQUIRE(result.Value.Operation == WowTest::PetBattleGetStateOperation);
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

    SECTION("pet-battle get-state missing target fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"pb-1","operation":"pet-battle.get-state"})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("pet-battle get-state wrong target type fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"pb-1","operation":"pet-battle.get-state","target":1})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("pet-battle get-state unknown target field fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"pb-1","operation":"pet-battle.get-state","target":{"characterGuid":123,"extra":1}})");
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InvalidRequestErrorCode);
    }

    SECTION("pet-battle get-state unknown top-level field fails")
    {
        WowTest::ParseResult result = WowTest::ParseRequestBody(R"({"schemaVersion":1,"requestId":"pb-1","operation":"pet-battle.get-state","target":{"characterGuid":123},"extra":1})");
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

    SECTION("pet-battle not-in-battle normalization and response serialize only minimal fields")
    {
        WowTest::DispatchResult normalized = WowTest::NormalizePetBattleState(123, "Dad", false, false, false, 0);
        REQUIRE(normalized.Success);
        REQUIRE(normalized.PetBattle.has_value());
        REQUIRE(static_cast<int>(normalized.PetBattle->State) == static_cast<int>(WowTest::PetBattleStateKind::NotInBattle));
        REQUIRE_FALSE(normalized.PetBattle->Status.has_value());
        REQUIRE_FALSE(normalized.PetBattle->Round.has_value());

        WowTest::Request request;
        request.SchemaVersion = 1;
        request.RequestId = "pb-1";
        request.Operation = "pet-battle.get-state";

        std::string response = WowTest::BuildPetBattleStateSuccessResponse(request, *normalized.PetBattle);
        REQUIRE(response.find("pet-battle.get-state") != std::string::npos);
        REQUIRE(response.find("\"state\":\"not-in-battle\"") != std::string::npos);
        REQUIRE(response.find("\"status\"") == std::string::npos);
        REQUIRE(response.find("\"round\"") == std::string::npos);
        REQUIRE(response.find("health") == std::string::npos);
        REQUIRE(response.find("species") == std::string::npos);
        REQUIRE(response.find("ProxyGuid") == std::string::npos);
        REQUIRE(response.find("0x") == std::string::npos);
    }

    SECTION("pet-battle active opening normalization serializes round")
    {
        WowTest::DispatchResult normalized = WowTest::NormalizePetBattleState(123, "Dad", true, false, false, 7);
        REQUIRE(normalized.Success);
        REQUIRE(normalized.PetBattle.has_value());
        REQUIRE(static_cast<int>(normalized.PetBattle->State) == static_cast<int>(WowTest::PetBattleStateKind::Active));
        REQUIRE(static_cast<int>(*normalized.PetBattle->Status) == static_cast<int>(WowTest::PetBattleStatusKind::Opening));
        REQUIRE(normalized.PetBattle->Round == 7u);

        WowTest::Request request;
        request.SchemaVersion = 1;
        request.RequestId = "pb-2";
        request.Operation = "pet-battle.get-state";

        std::string response = WowTest::BuildPetBattleStateSuccessResponse(request, *normalized.PetBattle);
        REQUIRE(response.find("\"state\":\"active\"") != std::string::npos);
        REQUIRE(response.find("\"status\":\"opening\"") != std::string::npos);
        REQUIRE(response.find("\"round\":7") != std::string::npos);
        REQUIRE(response.find("petGuid") == std::string::npos);
        REQUIRE(response.find("ability") == std::string::npos);
        REQUIRE(response.find("aura") == std::string::npos);
    }

    SECTION("pet-battle active awaiting-input normalization serializes")
    {
        WowTest::DispatchResult normalized = WowTest::NormalizePetBattleState(123, "Dad", true, true, false, 2);
        REQUIRE(normalized.Success);
        REQUIRE(normalized.PetBattle.has_value());
        REQUIRE(static_cast<int>(*normalized.PetBattle->Status) == static_cast<int>(WowTest::PetBattleStatusKind::AwaitingInput));
        REQUIRE(normalized.PetBattle->Round == 2u);
    }

    SECTION("pet-battle active finalizing normalization serializes")
    {
        WowTest::DispatchResult normalized = WowTest::NormalizePetBattleState(123, "Dad", true, false, true, 5);
        REQUIRE(normalized.Success);
        REQUIRE(normalized.PetBattle.has_value());
        REQUIRE(static_cast<int>(*normalized.PetBattle->Status) == static_cast<int>(WowTest::PetBattleStatusKind::Finalizing));
        REQUIRE(normalized.PetBattle->Round == 5u);
    }

    SECTION("pet-battle inconsistent not-active state fails")
    {
        WowTest::DispatchResult normalized = WowTest::NormalizePetBattleState(123, "Dad", false, true, false, 0);
        REQUIRE_FALSE(normalized.Success);
        REQUIRE(normalized.ErrorCode == WowTest::PetBattleStateInconsistentErrorCode);
    }

    SECTION("move success response serializes accepted destination")
    {
        WowTest::Request request;
        request.SchemaVersion = 1;
        request.RequestId = "move-1";
        request.Operation = "character.move";

        WowTest::CharacterState state;
        state.CharacterGuid = 123;
        state.CharacterName = "Dad";

        WowTest::RequestedDestination destination;
        destination.MapId = 0;
        destination.X = 4.0f;
        destination.Y = 5.0f;
        destination.Z = 6.0f;
        destination.Orientation = 0.75f;

        std::string response = WowTest::BuildCharacterMoveSuccessResponse(request, state, destination, true);
        REQUIRE(response.find("move-1") != std::string::npos);
        REQUIRE(response.find("character.move") != std::string::npos);
        REQUIRE(response.find("\"accepted\":true") != std::string::npos);
        REQUIRE(response.find("\"guid\":123") != std::string::npos);
        REQUIRE(response.find("\"map\":0") != std::string::npos);
        REQUIRE(response.find("\"orientation\":0.75") != std::string::npos);
    }

    SECTION("new stable errors serialize")
    {
        std::string targetNotAllowed = WowTest::BuildErrorResponse(std::string("req-123"), std::string("character.get-state"), WowTest::TargetNotAllowedErrorCode, "The requested character is not allowed for WowTest state access.");
        std::string characterUnavailable = WowTest::BuildErrorResponse(std::string("req-123"), std::string("character.get-state"), WowTest::CharacterSessionUnavailableErrorCode, "The configured character is not available in world.");
        std::string timeout = WowTest::BuildErrorResponse(std::string("req-123"), std::string("character.get-state"), WowTest::WorldDispatchTimeoutErrorCode, "WowTest request timed out waiting for world thread execution.");
        std::string internal = WowTest::BuildErrorResponse(std::string("req-123"), std::string("character.get-state"), WowTest::InternalErrorCode, "WowTest failed while resolving live character state.");
        std::string petBattleInconsistent = WowTest::BuildErrorResponse(std::string("req-123"), std::string("pet-battle.get-state"), WowTest::PetBattleStateInconsistentErrorCode, "WowTest could not represent the current pet-battle state coherently.");
        std::string crossMap = WowTest::BuildErrorResponse(std::string("req-123"), std::string("character.move"), WowTest::UnsupportedCrossMapMoveErrorCode, "character.move currently supports only same-map movement.");
        std::string invalidDestination = WowTest::BuildErrorResponse(std::string("req-123"), std::string("character.move"), WowTest::InvalidDestinationErrorCode, "Destination map or coordinates are invalid for character.move.");
        std::string movementRejected = WowTest::BuildErrorResponse(std::string("req-123"), std::string("character.move"), WowTest::MovementRejectedErrorCode, "Player::TeleportTo rejected the requested same-map movement.");

        REQUIRE(targetNotAllowed.find(WowTest::TargetNotAllowedErrorCode.data()) != std::string::npos);
        REQUIRE(characterUnavailable.find(WowTest::CharacterSessionUnavailableErrorCode.data()) != std::string::npos);
        REQUIRE(timeout.find(WowTest::WorldDispatchTimeoutErrorCode.data()) != std::string::npos);
        REQUIRE(internal.find(WowTest::InternalErrorCode.data()) != std::string::npos);
        REQUIRE(petBattleInconsistent.find(WowTest::PetBattleStateInconsistentErrorCode.data()) != std::string::npos);
        REQUIRE(crossMap.find(WowTest::UnsupportedCrossMapMoveErrorCode.data()) != std::string::npos);
        REQUIRE(invalidDestination.find(WowTest::InvalidDestinationErrorCode.data()) != std::string::npos);
        REQUIRE(movementRejected.find(WowTest::MovementRejectedErrorCode.data()) != std::string::npos);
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
