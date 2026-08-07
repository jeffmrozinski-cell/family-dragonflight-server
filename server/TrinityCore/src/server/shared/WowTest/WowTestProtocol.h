#ifndef TRINITYCORE_WOWTEST_PROTOCOL_H
#define TRINITYCORE_WOWTEST_PROTOCOL_H

#include "Define.h"
#include "Optional.h"
#include "WowTestConfig.h"
#include <boost/asio/ip/address.hpp>
#include <string>
#include <string_view>

namespace WowTest
{
constexpr std::string_view Route = "/wowtest/v1";
constexpr std::string_view HealthOperation = "health";
constexpr std::string_view CharacterGetStateOperation = "character.get-state";
constexpr std::string_view PetBattleGetStateOperation = "pet-battle.get-state";
constexpr std::string_view CharacterMoveOperation = "character.move";
constexpr std::string_view JsonContentType = "application/json";
constexpr std::string_view BearerPrefix = "Bearer ";
constexpr std::string_view InvalidRequestErrorCode = "invalid-request";
constexpr std::string_view UnsupportedSchemaVersionErrorCode = "unsupported-schema-version";
constexpr std::string_view UnknownOperationErrorCode = "unknown-operation";
constexpr std::string_view TargetNotAllowedErrorCode = "target-not-allowed";
constexpr std::string_view CharacterSessionUnavailableErrorCode = "character-session-unavailable";
constexpr std::string_view PetBattleStateInconsistentErrorCode = "pet-battle-state-inconsistent";
constexpr std::string_view WorldDispatchTimeoutErrorCode = "world-dispatch-timeout";
constexpr std::string_view InvalidDestinationErrorCode = "invalid-destination";
constexpr std::string_view UnsupportedCrossMapMoveErrorCode = "unsupported-cross-map-move";
constexpr std::string_view MovementRejectedErrorCode = "movement-rejected";
constexpr std::string_view InternalErrorCode = "internal-error";

enum class PetBattleStateKind : uint8
{
    NotInBattle,
    Active
};

enum class PetBattleStatusKind : uint8
{
    Opening,
    AwaitingInput,
    Finalizing
};

struct RequestTarget
{
    uint64 CharacterGuid = 0;
};

struct RequestedDestination
{
    uint32 MapId = 0;
    float X = 0.0f;
    float Y = 0.0f;
    float Z = 0.0f;
    float Orientation = 0.0f;
};

struct Request
{
    uint32 SchemaVersion = 0;
    std::string RequestId;
    std::string Operation;
    Optional<RequestTarget> Target;
    Optional<RequestedDestination> Destination;
};

struct CharacterState
{
    uint64 CharacterGuid = 0;
    std::string CharacterName;
    uint32 MapId = 0;
    uint32 InstanceId = 0;
    float X = 0.0f;
    float Y = 0.0f;
    float Z = 0.0f;
    float Orientation = 0.0f;
};

struct PetBattleState
{
    uint64 CharacterGuid = 0;
    std::string CharacterName;
    PetBattleStateKind State = PetBattleStateKind::NotInBattle;
    Optional<PetBattleStatusKind> Status;
    Optional<uint32> Round;
};

struct DispatchResult
{
    bool Success = false;
    Optional<CharacterState> State;
    Optional<PetBattleState> PetBattle;
    Optional<RequestedDestination> Destination;
    bool Accepted = false;
    std::string ErrorCode;
    std::string ErrorMessage;
};

struct ParseResult
{
    bool Success = false;
    Request Value;
    Optional<std::string> SafeRequestId;
    Optional<std::string> SafeOperation;
    std::string ErrorCode;
    std::string ErrorMessage;
};

TC_SHARED_API Optional<std::string> ExtractBearerToken(std::string_view authorizationHeader);
TC_SHARED_API bool IsExactJsonContentType(std::string_view contentTypeHeader);
TC_SHARED_API ParseResult ParseRequestBody(std::string_view body);
TC_SHARED_API DispatchResult ValidateCharacterGetStateTarget(uint64 configuredAllowedGuid, uint64 requestedGuid);
TC_SHARED_API DispatchResult NormalizePetBattleState(uint64 characterGuid, std::string characterName, bool active, bool readyForInput, bool finalizing, uint32 round);
TC_SHARED_API std::string BuildHealthSuccessResponse(Request const& request);
TC_SHARED_API std::string BuildCharacterStateSuccessResponse(Request const& request, CharacterState const& state);
TC_SHARED_API std::string BuildPetBattleStateSuccessResponse(Request const& request, PetBattleState const& state);
TC_SHARED_API std::string BuildCharacterMoveSuccessResponse(Request const& request, CharacterState const& state, RequestedDestination const& destination, bool accepted);
TC_SHARED_API std::string BuildErrorResponse(Optional<std::string> requestId, Optional<std::string> operation, std::string_view errorCode, std::string_view errorMessage);
}

#endif // TRINITYCORE_WOWTEST_PROTOCOL_H
