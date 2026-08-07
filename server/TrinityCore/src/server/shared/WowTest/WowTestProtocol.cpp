#include "WowTestProtocol.h"

#include <rapidjson/document.h>
#include <rapidjson/stringbuffer.h>
#include <rapidjson/writer.h>
#include <cctype>
#include <cmath>
#include <string>
#include <string_view>

namespace WowTest
{
namespace
{
std::string_view TrimAsciiWhitespace(std::string_view text)
{
    while (!text.empty() && std::isspace(static_cast<unsigned char>(text.front())))
        text.remove_prefix(1);

    while (!text.empty() && std::isspace(static_cast<unsigned char>(text.back())))
        text.remove_suffix(1);

    return text;
}

bool EqualsIgnoreCase(std::string_view lhs, std::string_view rhs)
{
    if (lhs.length() != rhs.length())
        return false;

    for (std::size_t i = 0; i < lhs.length(); ++i)
        if (std::tolower(static_cast<unsigned char>(lhs[i])) != std::tolower(static_cast<unsigned char>(rhs[i])))
            return false;

    return true;
}

std::string SerializeResponse(Optional<std::string> requestId, Optional<std::string> operation, bool success, std::string_view resultKey, std::string_view resultValue,
    std::string_view errorCode, std::string_view errorMessage)
{
    rapidjson::Document document;
    auto& allocator = document.GetAllocator();
    document.SetObject();

    document.AddMember("schemaVersion", WowTest::SchemaVersion, allocator);

    if (requestId)
        document.AddMember("requestId", rapidjson::Value(requestId->c_str(), allocator), allocator);
    else
        document.AddMember("requestId", rapidjson::Value().SetNull(), allocator);

    document.AddMember("status", rapidjson::Value(success ? "success" : "error", allocator), allocator);

    if (operation)
        document.AddMember("operation", rapidjson::Value(operation->c_str(), allocator), allocator);
    else
        document.AddMember("operation", rapidjson::Value().SetNull(), allocator);

    if (success)
    {
        rapidjson::Value result(rapidjson::kObjectType);
        rapidjson::Value resultKeyValue;
        resultKeyValue.SetString(resultKey.data(), static_cast<rapidjson::SizeType>(resultKey.length()), allocator);
        rapidjson::Value resultValueValue;
        resultValueValue.SetString(resultValue.data(), static_cast<rapidjson::SizeType>(resultValue.length()), allocator);
        result.AddMember(resultKeyValue.Move(), resultValueValue.Move(), allocator);
        document.AddMember("result", result.Move(), allocator);
        document.AddMember("error", rapidjson::Value().SetNull(), allocator);
    }
    else
    {
        document.AddMember("result", rapidjson::Value().SetNull(), allocator);

        rapidjson::Value error(rapidjson::kObjectType);
        rapidjson::Value errorCodeValue;
        errorCodeValue.SetString(errorCode.data(), static_cast<rapidjson::SizeType>(errorCode.length()), allocator);
        rapidjson::Value errorMessageValue;
        errorMessageValue.SetString(errorMessage.data(), static_cast<rapidjson::SizeType>(errorMessage.length()), allocator);
        error.AddMember("code", errorCodeValue.Move(), allocator);
        error.AddMember("message", errorMessageValue.Move(), allocator);
        document.AddMember("error", error.Move(), allocator);
    }

    rapidjson::StringBuffer buffer;
    rapidjson::Writer<rapidjson::StringBuffer> writer(buffer);
    document.Accept(writer);
    return buffer.GetString();
}

bool TryParseFiniteFloat(rapidjson::Value const& value, float& out)
{
    if (!value.IsNumber())
        return false;

    double parsed = value.GetDouble();
    if (!std::isfinite(parsed))
        return false;

    out = static_cast<float>(parsed);
    return std::isfinite(out);
}

Optional<uint64> ParseTargetCharacterGuid(rapidjson::Value const& target, ParseResult& result)
{
    if (!target.IsObject())
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "target must be a JSON object.";
        return {};
    }

    if (target.MemberCount() != 1)
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "target must contain exactly characterGuid.";
        return {};
    }

    auto characterGuid = target.FindMember("characterGuid");
    if (characterGuid == target.MemberEnd())
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "target.characterGuid is required.";
        return {};
    }

    if (!characterGuid->value.IsUint64())
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "target.characterGuid must be a positive integer.";
        return {};
    }

    uint64 guid = characterGuid->value.GetUint64();
    if (guid == 0)
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "target.characterGuid must be greater than zero.";
        return {};
    }

    return guid;
}

Optional<RequestedDestination> ParseDestination(rapidjson::Value const& destination, ParseResult& result)
{
    if (!destination.IsObject())
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "destination must be a JSON object.";
        return {};
    }

    if (destination.MemberCount() != 5)
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "destination must contain exactly map, x, y, z, and orientation.";
        return {};
    }

    auto map = destination.FindMember("map");
    auto x = destination.FindMember("x");
    auto y = destination.FindMember("y");
    auto z = destination.FindMember("z");
    auto orientation = destination.FindMember("orientation");

    if (map == destination.MemberEnd() || x == destination.MemberEnd() || y == destination.MemberEnd() || z == destination.MemberEnd() || orientation == destination.MemberEnd())
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "destination.map, destination.x, destination.y, destination.z, and destination.orientation are required.";
        return {};
    }

    if (!map->value.IsUint())
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "destination.map must be a nonnegative integer.";
        return {};
    }

    RequestedDestination parsedDestination;
    parsedDestination.MapId = map->value.GetUint();

    if (!TryParseFiniteFloat(x->value, parsedDestination.X) || !TryParseFiniteFloat(y->value, parsedDestination.Y)
        || !TryParseFiniteFloat(z->value, parsedDestination.Z) || !TryParseFiniteFloat(orientation->value, parsedDestination.Orientation))
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "destination coordinates and orientation must be finite numeric values.";
        return {};
    }

    return parsedDestination;
}

char const* ToPetBattleStateString(PetBattleStateKind state)
{
    switch (state)
    {
        case PetBattleStateKind::NotInBattle:
            return "not-in-battle";
        case PetBattleStateKind::Active:
            return "active";
        default:
            return "active";
    }
}

char const* ToPetBattleStatusString(PetBattleStatusKind status)
{
    switch (status)
    {
        case PetBattleStatusKind::Opening:
            return "opening";
        case PetBattleStatusKind::AwaitingInput:
            return "awaiting-input";
        case PetBattleStatusKind::Finalizing:
            return "finalizing";
        default:
            return "opening";
    }
}
}

Optional<std::string> ExtractBearerToken(std::string_view authorizationHeader)
{
    if (!authorizationHeader.starts_with(BearerPrefix))
        return {};

    std::string_view token = authorizationHeader.substr(BearerPrefix.length());
    if (token.empty())
        return {};

    if (token.find_first_of(" \t\r\n") != std::string_view::npos)
        return {};

    return std::string(token);
}

bool IsExactJsonContentType(std::string_view contentTypeHeader)
{
    contentTypeHeader = TrimAsciiWhitespace(contentTypeHeader);
    return EqualsIgnoreCase(contentTypeHeader, JsonContentType);
}

ParseResult ParseRequestBody(std::string_view body)
{
    ParseResult result;

    rapidjson::Document document;
    document.Parse(body.data(), body.size());

    if (document.HasParseError())
    {
        result.ErrorCode = "malformed-json";
        result.ErrorMessage = "Request body is not valid JSON.";
        return result;
    }

    if (!document.IsObject())
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "Request body must be a JSON object.";
        return result;
    }

    auto schemaVersion = document.FindMember("schemaVersion");
    auto requestId = document.FindMember("requestId");
    auto operation = document.FindMember("operation");

    if (schemaVersion == document.MemberEnd() || requestId == document.MemberEnd() || operation == document.MemberEnd())
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "Request body is missing one or more required fields.";
        return result;
    }

    if (!schemaVersion->value.IsUint())
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "schemaVersion must be an unsigned integer.";
        return result;
    }

    if (!requestId->value.IsString() || requestId->value.GetStringLength() == 0)
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "requestId must be a nonempty string.";
        return result;
    }

    if (!operation->value.IsString() || operation->value.GetStringLength() == 0)
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "operation must be a nonempty string.";
        return result;
    }

    result.SafeRequestId = std::string(requestId->value.GetString(), requestId->value.GetStringLength());
    result.SafeOperation = std::string(operation->value.GetString(), operation->value.GetStringLength());
    result.Value.SchemaVersion = schemaVersion->value.GetUint();
    result.Value.RequestId = *result.SafeRequestId;
    result.Value.Operation = *result.SafeOperation;

    if (result.Value.SchemaVersion != SchemaVersion)
    {
        result.ErrorCode = UnsupportedSchemaVersionErrorCode;
        result.ErrorMessage = "Only schemaVersion 1 is supported.";
        return result;
    }

    if (result.Value.Operation == HealthOperation)
    {
        if (document.MemberCount() != 3)
        {
            result.ErrorCode = InvalidRequestErrorCode;
            result.ErrorMessage = "Health requests must contain only schemaVersion, requestId, and operation.";
            return result;
        }

        result.Success = true;
        return result;
    }

    if (result.Value.Operation == CharacterGetStateOperation)
    {
        if (document.MemberCount() != 4)
        {
            result.ErrorCode = InvalidRequestErrorCode;
            result.ErrorMessage = "character.get-state requests must contain exactly schemaVersion, requestId, operation, and target.";
            return result;
        }

        auto target = document.FindMember("target");
        if (target == document.MemberEnd())
        {
            result.ErrorCode = InvalidRequestErrorCode;
            result.ErrorMessage = "target is required.";
            return result;
        }

        Optional<uint64> guid = ParseTargetCharacterGuid(target->value, result);
        if (!guid)
            return result;

        result.Value.Target = RequestTarget{ *guid };
        result.Success = true;
        return result;
    }

    if (result.Value.Operation == PetBattleGetStateOperation)
    {
        if (document.MemberCount() != 4)
        {
            result.ErrorCode = InvalidRequestErrorCode;
            result.ErrorMessage = "pet-battle.get-state requests must contain exactly schemaVersion, requestId, operation, and target.";
            return result;
        }

        auto target = document.FindMember("target");
        if (target == document.MemberEnd())
        {
            result.ErrorCode = InvalidRequestErrorCode;
            result.ErrorMessage = "target is required.";
            return result;
        }

        Optional<uint64> guid = ParseTargetCharacterGuid(target->value, result);
        if (!guid)
            return result;

        result.Value.Target = RequestTarget{ *guid };
        result.Success = true;
        return result;
    }

    if (result.Value.Operation == CharacterMoveOperation)
    {
        if (document.MemberCount() != 5)
        {
            result.ErrorCode = InvalidRequestErrorCode;
            result.ErrorMessage = "character.move requests must contain exactly schemaVersion, requestId, operation, target, and destination.";
            return result;
        }

        auto target = document.FindMember("target");
        if (target == document.MemberEnd())
        {
            result.ErrorCode = InvalidRequestErrorCode;
            result.ErrorMessage = "target is required.";
            return result;
        }

        auto destination = document.FindMember("destination");
        if (destination == document.MemberEnd())
        {
            result.ErrorCode = InvalidRequestErrorCode;
            result.ErrorMessage = "destination is required.";
            return result;
        }

        Optional<uint64> guid = ParseTargetCharacterGuid(target->value, result);
        if (!guid)
            return result;

        Optional<RequestedDestination> parsedDestination = ParseDestination(destination->value, result);
        if (!parsedDestination)
            return result;

        result.Value.Target = RequestTarget{ *guid };
        result.Value.Destination = *parsedDestination;
        result.Success = true;
        return result;
    }

    if (document.MemberCount() != 3)
    {
        result.ErrorCode = InvalidRequestErrorCode;
        result.ErrorMessage = "Unsupported operation requests must not include additional fields.";
        return result;
    }

    result.ErrorCode = UnknownOperationErrorCode;
    result.ErrorMessage = "Unsupported operation requested.";
    return result;
}

DispatchResult ValidateCharacterGetStateTarget(uint64 configuredAllowedGuid, uint64 requestedGuid)
{
    if (configuredAllowedGuid == 0 || configuredAllowedGuid != requestedGuid)
    {
        DispatchResult result;
        result.Success = false;
        result.ErrorCode = TargetNotAllowedErrorCode;
        result.ErrorMessage = "The requested character is not allowed for WowTest state access.";
        return result;
    }

    DispatchResult result;
    result.Success = true;
    return result;
}

DispatchResult NormalizePetBattleState(uint64 characterGuid, std::string characterName, bool active, bool readyForInput, bool finalizing, uint32 round)
{
    DispatchResult result;
    result.Success = true;

    PetBattleState state;
    state.CharacterGuid = characterGuid;
    state.CharacterName = std::move(characterName);

    if (!active)
    {
        if (readyForInput || finalizing || round != 0)
        {
            result.Success = false;
            result.ErrorCode = PetBattleStateInconsistentErrorCode;
            result.ErrorMessage = "WowTest could not represent the current pet-battle state coherently.";
            return result;
        }

        state.State = PetBattleStateKind::NotInBattle;
        result.PetBattle = std::move(state);
        return result;
    }

    state.State = PetBattleStateKind::Active;
    state.Round = round;
    if (finalizing)
        state.Status = PetBattleStatusKind::Finalizing;
    else if (readyForInput)
        state.Status = PetBattleStatusKind::AwaitingInput;
    else
        state.Status = PetBattleStatusKind::Opening;

    result.PetBattle = std::move(state);
    return result;
}

std::string BuildHealthSuccessResponse(Request const& request)
{
    return SerializeResponse(request.RequestId, request.Operation, true, "worldserver", "ready", {}, {});
}

std::string BuildCharacterStateSuccessResponse(Request const& request, CharacterState const& state)
{
    rapidjson::Document document;
    auto& allocator = document.GetAllocator();
    document.SetObject();

    document.AddMember("schemaVersion", WowTest::SchemaVersion, allocator);
    document.AddMember("requestId", rapidjson::Value(request.RequestId.c_str(), allocator), allocator);
    document.AddMember("status", rapidjson::Value("success", allocator), allocator);
    document.AddMember("operation", rapidjson::Value(request.Operation.c_str(), allocator), allocator);

    rapidjson::Value result(rapidjson::kObjectType);

    rapidjson::Value character(rapidjson::kObjectType);
    character.AddMember("guid", state.CharacterGuid, allocator);
    character.AddMember("name", rapidjson::Value(state.CharacterName.c_str(), allocator), allocator);
    result.AddMember("character", character.Move(), allocator);

    rapidjson::Value liveState(rapidjson::kObjectType);
    liveState.AddMember("map", state.MapId, allocator);
    liveState.AddMember("instanceId", state.InstanceId, allocator);
    liveState.AddMember("x", state.X, allocator);
    liveState.AddMember("y", state.Y, allocator);
    liveState.AddMember("z", state.Z, allocator);
    liveState.AddMember("orientation", state.Orientation, allocator);
    result.AddMember("state", liveState.Move(), allocator);

    document.AddMember("result", result.Move(), allocator);
    document.AddMember("error", rapidjson::Value().SetNull(), allocator);

    rapidjson::StringBuffer buffer;
    rapidjson::Writer<rapidjson::StringBuffer> writer(buffer);
    document.Accept(writer);
    return buffer.GetString();
}

std::string BuildPetBattleStateSuccessResponse(Request const& request, PetBattleState const& state)
{
    rapidjson::Document document;
    auto& allocator = document.GetAllocator();
    document.SetObject();

    document.AddMember("schemaVersion", WowTest::SchemaVersion, allocator);
    document.AddMember("requestId", rapidjson::Value(request.RequestId.c_str(), allocator), allocator);
    document.AddMember("status", rapidjson::Value("success", allocator), allocator);
    document.AddMember("operation", rapidjson::Value(request.Operation.c_str(), allocator), allocator);

    rapidjson::Value result(rapidjson::kObjectType);

    rapidjson::Value character(rapidjson::kObjectType);
    character.AddMember("guid", state.CharacterGuid, allocator);
    character.AddMember("name", rapidjson::Value(state.CharacterName.c_str(), allocator), allocator);
    result.AddMember("character", character.Move(), allocator);

    rapidjson::Value battle(rapidjson::kObjectType);
    battle.AddMember("state", rapidjson::Value(ToPetBattleStateString(state.State), allocator), allocator);

    if (state.State == PetBattleStateKind::Active)
    {
        if (!state.Status || !state.Round)
            return BuildErrorResponse(request.RequestId, request.Operation, InternalErrorCode, "WowTest pet-battle state payload was incomplete.");

        battle.AddMember("status", rapidjson::Value(ToPetBattleStatusString(*state.Status), allocator), allocator);
        battle.AddMember("round", *state.Round, allocator);
    }

    result.AddMember("battle", battle.Move(), allocator);

    document.AddMember("result", result.Move(), allocator);
    document.AddMember("error", rapidjson::Value().SetNull(), allocator);

    rapidjson::StringBuffer buffer;
    rapidjson::Writer<rapidjson::StringBuffer> writer(buffer);
    document.Accept(writer);
    return buffer.GetString();
}

std::string BuildCharacterMoveSuccessResponse(Request const& request, CharacterState const& state, RequestedDestination const& destination, bool accepted)
{
    rapidjson::Document document;
    auto& allocator = document.GetAllocator();
    document.SetObject();

    document.AddMember("schemaVersion", WowTest::SchemaVersion, allocator);
    document.AddMember("requestId", rapidjson::Value(request.RequestId.c_str(), allocator), allocator);
    document.AddMember("status", rapidjson::Value("success", allocator), allocator);
    document.AddMember("operation", rapidjson::Value(request.Operation.c_str(), allocator), allocator);

    rapidjson::Value result(rapidjson::kObjectType);

    rapidjson::Value character(rapidjson::kObjectType);
    character.AddMember("guid", state.CharacterGuid, allocator);
    character.AddMember("name", rapidjson::Value(state.CharacterName.c_str(), allocator), allocator);
    result.AddMember("character", character.Move(), allocator);

    rapidjson::Value destinationValue(rapidjson::kObjectType);
    destinationValue.AddMember("map", destination.MapId, allocator);
    destinationValue.AddMember("x", destination.X, allocator);
    destinationValue.AddMember("y", destination.Y, allocator);
    destinationValue.AddMember("z", destination.Z, allocator);
    destinationValue.AddMember("orientation", destination.Orientation, allocator);
    result.AddMember("destination", destinationValue.Move(), allocator);
    result.AddMember("accepted", accepted, allocator);

    document.AddMember("result", result.Move(), allocator);
    document.AddMember("error", rapidjson::Value().SetNull(), allocator);

    rapidjson::StringBuffer buffer;
    rapidjson::Writer<rapidjson::StringBuffer> writer(buffer);
    document.Accept(writer);
    return buffer.GetString();
}

std::string BuildErrorResponse(Optional<std::string> requestId, Optional<std::string> operation, std::string_view errorCode, std::string_view errorMessage)
{
    return SerializeResponse(std::move(requestId), std::move(operation), false, {}, {}, errorCode, errorMessage);
}
}
