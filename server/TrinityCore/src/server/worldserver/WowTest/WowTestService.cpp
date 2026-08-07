#include "WowTestService.h"

#include "Configuration/Config.h"
#include "MapManager.h"
#include "ObjectMgr.h"
#include "ObjectAccessor.h"
#include "Player.h"
#include "Position.h"
#include "World.h"
#include "WorldSession.h"
#include "WowTest/WowTestConfig.h"
#include "WowTest/WowTestDispatch.h"
#include "Util.h"
#include <boost/beast/http/field.hpp>
#include <future>

namespace WowTest
{
namespace
{
WowTestService* ActiveService = nullptr;

void OnWowTestSocketAccept(boost::asio::ip::tcp::socket&& socket, uint32 threadIndex)
{
    if (WowTestService* service = WowTestService::GetActive())
        service->OnSocketOpen(std::move(socket), threadIndex);
}

DispatchResult BuildCharacterSessionUnavailableResult()
{
    DispatchResult result;
    result.Success = false;
    result.ErrorCode = CharacterSessionUnavailableErrorCode;
    result.ErrorMessage = "The configured character is not available in world.";
    return result;
}

DispatchResult CollectCharacterState(uint64 characterGuid)
{
    try
    {
        ObjectGuid const guid = ObjectGuid::Create<HighGuid::Player>(characterGuid);
        Player* player = ObjectAccessor::FindConnectedPlayer(guid);
        if (!player || !player->IsInWorld() || player->GetSession() == nullptr)
            return BuildCharacterSessionUnavailableResult();

        DispatchResult result;
        result.Success = true;
        result.State = CharacterState
        {
            .CharacterGuid = player->GetGUID().GetCounter(),
            .CharacterName = player->GetName(),
            .MapId = player->GetMapId(),
            .InstanceId = player->GetInstanceId(),
            .X = player->GetPositionX(),
            .Y = player->GetPositionY(),
            .Z = player->GetPositionZ(),
            .Orientation = player->GetOrientation()
        };
        return result;
    }
    catch (...)
    {
        DispatchResult result;
        result.Success = false;
        result.ErrorCode = InternalErrorCode;
        result.ErrorMessage = "WowTest failed while resolving live character state.";
        return result;
    }
}

DispatchResult CollectPetBattleState(uint64 characterGuid)
{
    try
    {
        ObjectGuid const guid = ObjectGuid::Create<HighGuid::Player>(characterGuid);
        Player* player = ObjectAccessor::FindConnectedPlayer(guid);
        if (!player || !player->IsInWorld() || player->GetSession() == nullptr)
            return BuildCharacterSessionUnavailableResult();

        WorldSession::PetBattleTestState const& petBattleState = player->GetSession()->GetPetBattleTestState();
        return NormalizePetBattleState(
            player->GetGUID().GetCounter(),
            player->GetName(),
            petBattleState.Active,
            petBattleState.ReadyForInput,
            petBattleState.Finalizing,
            petBattleState.Round);
    }
    catch (...)
    {
        DispatchResult result;
        result.Success = false;
        result.ErrorCode = InternalErrorCode;
        result.ErrorMessage = "WowTest failed while resolving live pet-battle state.";
        return result;
    }
}

DispatchResult BuildInvalidDestinationResult(std::string_view message)
{
    DispatchResult result;
    result.Success = false;
    result.ErrorCode = InvalidDestinationErrorCode;
    result.ErrorMessage = std::string(message);
    return result;
}

DispatchResult BuildMoveErrorResult(std::string_view code, std::string_view message)
{
    DispatchResult result;
    result.Success = false;
    result.ErrorCode = std::string(code);
    result.ErrorMessage = std::string(message);
    return result;
}

}

WowTestHttpSession::WowTestHttpSession(boost::asio::ip::tcp::socket&& socket)
    : Trinity::Net::Http::Socket<WowTestHttpSession>(std::move(socket))
{
}

void WowTestHttpSession::Start()
{
    TC_LOG_DEBUG("server.http.wowtest", "{} Accepted connection", this->GetClientInfo());
    this->ResetHttpParser();
    this->AsyncRead();
}

Trinity::Net::Http::RequestHandlerResult WowTestHttpSession::RequestHandler(Trinity::Net::Http::RequestContext& context)
{
    TC_LOG_DEBUG("server.http.wowtest", "{} Request received: {} {}", this->GetClientInfo(),
        Trinity::Net::Http::ToStdStringView(context.request.method_string()), Trinity::Net::Http::ToStdStringView(context.request.target()));

    WowTestService* service = WowTestService::GetActive();
    if (!service)
    {
        TC_LOG_ERROR("server.http.wowtest", "{} WowTest service is inactive", this->GetClientInfo());
        return Trinity::Net::Http::RequestHandlerResult::Error;
    }

    return service->HandleRequest(this->shared_from_this(), context);
}

void WowTestHttpSession::OnClose()
{
    TC_LOG_DEBUG("server.http.wowtest", "{} Session closed", this->GetClientInfo());
}

WowTestService::WowTestService() : HttpService("wowtest"), _allowedCharacterGuid(0)
{
}

WowTestService* WowTestService::GetActive()
{
    return ActiveService;
}

void WowTestService::SetActive(WowTestService* service)
{
    ActiveService = service;
}

bool WowTestService::StartControlPlane(Trinity::Asio::IoContext& ioContext, std::string const& bindAddress, uint16 port, std::string token, uint64 allowedCharacterGuid)
{
    TC_LOG_INFO("server.http.wowtest", "Initializing WowTest control plane on {}:{}", bindAddress, port);

    if (!HttpService::StartNetwork(ioContext, bindAddress, port, 1))
        return false;

    _token = std::move(token);
    _allowedCharacterGuid = allowedCharacterGuid;

    RegisterHandler(boost::beast::http::verb::post, Route, [this](std::shared_ptr<WowTestHttpSession> session, Trinity::Net::Http::RequestContext& context)
    {
        return HandleRequest(std::move(session), context);
    }, Trinity::Net::Http::RequestHandlerFlag::DoNotLogRequestContent);

    SetActive(this);
    _acceptor->AsyncAcceptWithCallback<&OnWowTestSocketAccept>();

    TC_LOG_INFO("server.http.wowtest", "WowTest control plane started and accepting HTTP sessions");
    return true;
}

void WowTestService::StopNetwork()
{
    SetActive(nullptr);
    sWorld->GetWowTestDispatchQueue().Shutdown();
    HttpService::StopNetwork();
}

DispatchResult WowTestService::ExecuteCharacterMove(Request const& request, uint64 allowedCharacterGuid)
{
    try
    {
        if (!request.Target || !request.Destination)
            return BuildMoveErrorResult(InvalidRequestErrorCode, "character.move requests must include target and destination.");

        DispatchResult targetValidation = ValidateCharacterGetStateTarget(allowedCharacterGuid, request.Target->CharacterGuid);
        if (!targetValidation.Success)
            return targetValidation;

        ObjectGuid const guid = ObjectGuid::Create<HighGuid::Player>(request.Target->CharacterGuid);
        Player* player = ObjectAccessor::FindConnectedPlayer(guid);
        if (!player || !player->IsInWorld() || player->GetSession() == nullptr)
            return BuildCharacterSessionUnavailableResult();

        RequestedDestination destination = *request.Destination;
        CharacterState characterState
        {
            .CharacterGuid = player->GetGUID().GetCounter(),
            .CharacterName = player->GetName(),
            .MapId = player->GetMapId(),
            .InstanceId = player->GetInstanceId(),
            .X = player->GetPositionX(),
            .Y = player->GetPositionY(),
            .Z = player->GetPositionZ(),
            .Orientation = player->GetOrientation()
        };

        if (destination.MapId != player->GetMapId())
            return BuildMoveErrorResult(UnsupportedCrossMapMoveErrorCode, "character.move currently supports only same-map movement.");

        Position normalizedPosition(destination.X, destination.Y, destination.Z, Position::NormalizeOrientation(destination.Orientation));
        destination.Orientation = normalizedPosition.GetOrientation();

        if (!MapManager::IsValidMapCoord(destination.MapId, normalizedPosition) || sObjectMgr->IsTransportMap(destination.MapId))
            return BuildInvalidDestinationResult("Destination map or coordinates are invalid for character.move.");

        bool accepted = player->TeleportTo(destination.MapId, destination.X, destination.Y, destination.Z, destination.Orientation, TELE_TO_NONE, player->GetInstanceId());
        if (!accepted)
            return BuildMoveErrorResult(MovementRejectedErrorCode, "Player::TeleportTo rejected the requested same-map movement.");

        DispatchResult result;
        result.Success = true;
        result.State = characterState;
        result.Destination = destination;
        result.Accepted = true;
        return result;
    }
    catch (...)
    {
        return BuildMoveErrorResult(InternalErrorCode, "WowTest failed while executing character movement.");
    }
}

Trinity::Net::Http::RequestHandlerResult WowTestService::HandleRequest(std::shared_ptr<WowTestHttpSession> /*session*/, Trinity::Net::Http::RequestContext& context)
{
    TC_LOG_DEBUG("server.http.wowtest", "Handling request body size {}", context.request.body().size());

    if (!IsExactJsonContentType(context.request[boost::beast::http::field::content_type]))
    {
        context.response.result(boost::beast::http::status::unsupported_media_type);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.body() = BuildErrorResponse({}, {}, "invalid-content-type", "Content-Type must be application/json.");
        TC_LOG_DEBUG("server.http.wowtest", "Responding 415 invalid-content-type");
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    if (context.request.body().size() > MaxRequestBodyBytes)
    {
        context.response.result(boost::beast::http::status::payload_too_large);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.body() = BuildErrorResponse({}, {}, "request-too-large", "Request body exceeds the configured limit.");
        TC_LOG_DEBUG("server.http.wowtest", "Responding 413 request-too-large");
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    ParseResult parseResult = ParseRequestBody(context.request.body());
    if (!parseResult.Success)
    {
        context.response.result(parseResult.ErrorCode == "malformed-json" ? boost::beast::http::status::bad_request : boost::beast::http::status::unprocessable_entity);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, parseResult.ErrorCode, parseResult.ErrorMessage);
        TC_LOG_DEBUG("server.http.wowtest", "Responding {} {}", context.response.result_int(), parseResult.ErrorCode);
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    Optional<std::string> bearerToken = ExtractBearerToken(context.request[boost::beast::http::field::authorization]);
    if (!bearerToken || *bearerToken != _token)
    {
        context.response.result(boost::beast::http::status::unauthorized);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.set(boost::beast::http::field::www_authenticate, "Bearer");
        context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, "invalid-authentication", "Authorization must be exactly Bearer <configured token>.");
        TC_LOG_DEBUG("server.http.wowtest", "Responding 401 invalid-authentication");
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    if (parseResult.Value.Operation == HealthOperation)
    {
        context.response.result(boost::beast::http::status::ok);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.body() = BuildHealthSuccessResponse(parseResult.Value);
        TC_LOG_DEBUG("server.http.wowtest", "Responding 200 health");
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    if (parseResult.Value.Operation == CharacterGetStateOperation)
    {
        if (!parseResult.Value.Target)
        {
            context.response.result(boost::beast::http::status::unprocessable_entity);
            context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
            context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, InvalidRequestErrorCode, "character.get-state requests must include a target object.");
            TC_LOG_DEBUG("server.http.wowtest", "Responding 422 invalid-request");
            return Trinity::Net::Http::RequestHandlerResult::Handled;
        }

        DispatchResult targetValidation = ValidateCharacterGetStateTarget(_allowedCharacterGuid, parseResult.Value.Target->CharacterGuid);
        if (!targetValidation.Success)
        {
            context.response.result(boost::beast::http::status::forbidden);
            context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
            context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, targetValidation.ErrorCode, targetValidation.ErrorMessage);
            TC_LOG_DEBUG("server.http.wowtest", "Responding 403 {}", targetValidation.ErrorCode);
            return Trinity::Net::Http::RequestHandlerResult::Handled;
        }

        std::future<DispatchResult> future = sWorld->GetWowTestDispatchQueue().Enqueue([requestedGuid = parseResult.Value.Target->CharacterGuid]()
        {
            return CollectCharacterState(requestedGuid);
        });

        if (future.wait_for(WorldThreadDispatcher::Timeout) != std::future_status::ready)
        {
            context.response.result(boost::beast::http::status::gateway_timeout);
            context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
            context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, WorldDispatchTimeoutErrorCode, "WowTest request timed out waiting for world thread execution.");
            TC_LOG_DEBUG("server.http.wowtest", "Responding 504 world-dispatch-timeout");
            return Trinity::Net::Http::RequestHandlerResult::Handled;
        }

        DispatchResult dispatchResult = future.get();
        if (!dispatchResult.Success)
        {
            context.response.result(dispatchResult.ErrorCode == CharacterSessionUnavailableErrorCode ? boost::beast::http::status::not_found : boost::beast::http::status::internal_server_error);
            context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
            context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, dispatchResult.ErrorCode, dispatchResult.ErrorMessage);
            TC_LOG_DEBUG("server.http.wowtest", "Responding {} {}", context.response.result_int(), dispatchResult.ErrorCode);
            return Trinity::Net::Http::RequestHandlerResult::Handled;
        }

        if (!dispatchResult.State)
        {
            context.response.result(boost::beast::http::status::internal_server_error);
            context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
            context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, InternalErrorCode, "WowTest dispatch returned no state payload.");
            TC_LOG_DEBUG("server.http.wowtest", "Responding 500 internal-error (no state payload)");
            return Trinity::Net::Http::RequestHandlerResult::Handled;
        }

        context.response.result(boost::beast::http::status::ok);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.body() = BuildCharacterStateSuccessResponse(parseResult.Value, *dispatchResult.State);
        TC_LOG_DEBUG("server.http.wowtest", "Responding 200 character.get-state");
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    if (parseResult.Value.Operation == PetBattleGetStateOperation)
    {
        if (!parseResult.Value.Target)
        {
            context.response.result(boost::beast::http::status::unprocessable_entity);
            context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
            context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, InvalidRequestErrorCode, "pet-battle.get-state requests must include a target object.");
            TC_LOG_DEBUG("server.http.wowtest", "Responding 422 invalid-request");
            return Trinity::Net::Http::RequestHandlerResult::Handled;
        }

        DispatchResult targetValidation = ValidateCharacterGetStateTarget(_allowedCharacterGuid, parseResult.Value.Target->CharacterGuid);
        if (!targetValidation.Success)
        {
            context.response.result(boost::beast::http::status::forbidden);
            context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
            context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, targetValidation.ErrorCode, targetValidation.ErrorMessage);
            TC_LOG_DEBUG("server.http.wowtest", "Responding 403 {}", targetValidation.ErrorCode);
            return Trinity::Net::Http::RequestHandlerResult::Handled;
        }

        std::future<DispatchResult> future = sWorld->GetWowTestDispatchQueue().Enqueue([requestedGuid = parseResult.Value.Target->CharacterGuid]()
        {
            return CollectPetBattleState(requestedGuid);
        });

        if (future.wait_for(WorldThreadDispatcher::Timeout) != std::future_status::ready)
        {
            context.response.result(boost::beast::http::status::gateway_timeout);
            context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
            context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, WorldDispatchTimeoutErrorCode, "WowTest request timed out waiting for world thread execution.");
            TC_LOG_DEBUG("server.http.wowtest", "Responding 504 world-dispatch-timeout");
            return Trinity::Net::Http::RequestHandlerResult::Handled;
        }

        DispatchResult dispatchResult = future.get();
        if (!dispatchResult.Success)
        {
            boost::beast::http::status responseStatus = boost::beast::http::status::internal_server_error;
            if (dispatchResult.ErrorCode == CharacterSessionUnavailableErrorCode)
                responseStatus = boost::beast::http::status::not_found;
            else if (dispatchResult.ErrorCode == PetBattleStateInconsistentErrorCode)
                responseStatus = boost::beast::http::status::conflict;

            context.response.result(responseStatus);
            context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
            context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, dispatchResult.ErrorCode, dispatchResult.ErrorMessage);
            TC_LOG_DEBUG("server.http.wowtest", "Responding {} {}", context.response.result_int(), dispatchResult.ErrorCode);
            return Trinity::Net::Http::RequestHandlerResult::Handled;
        }

        if (!dispatchResult.PetBattle)
        {
            context.response.result(boost::beast::http::status::internal_server_error);
            context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
            context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, InternalErrorCode, "WowTest dispatch returned no pet-battle payload.");
            TC_LOG_DEBUG("server.http.wowtest", "Responding 500 internal-error (no pet-battle payload)");
            return Trinity::Net::Http::RequestHandlerResult::Handled;
        }

        context.response.result(boost::beast::http::status::ok);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.body() = BuildPetBattleStateSuccessResponse(parseResult.Value, *dispatchResult.PetBattle);
        TC_LOG_DEBUG("server.http.wowtest", "Responding 200 pet-battle.get-state");
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    if (parseResult.Value.Operation != CharacterMoveOperation || !parseResult.Value.Target || !parseResult.Value.Destination)
    {
        context.response.result(boost::beast::http::status::unprocessable_entity);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, InvalidRequestErrorCode, "character.move requests must include target and destination objects.");
        TC_LOG_DEBUG("server.http.wowtest", "Responding 422 invalid-request");
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    std::future<DispatchResult> future = sWorld->GetWowTestDispatchQueue().Enqueue([request = parseResult.Value, allowedCharacterGuid = _allowedCharacterGuid]()
    {
        return ExecuteCharacterMove(request, allowedCharacterGuid);
    });

    if (future.wait_for(WorldThreadDispatcher::Timeout) != std::future_status::ready)
    {
        context.response.result(boost::beast::http::status::gateway_timeout);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, WorldDispatchTimeoutErrorCode, "WowTest request timed out waiting for world thread execution.");
        TC_LOG_DEBUG("server.http.wowtest", "Responding 504 world-dispatch-timeout");
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    DispatchResult dispatchResult = future.get();
    if (!dispatchResult.Success)
    {
        boost::beast::http::status responseStatus = boost::beast::http::status::internal_server_error;
        if (dispatchResult.ErrorCode == TargetNotAllowedErrorCode)
            responseStatus = boost::beast::http::status::forbidden;
        else if (dispatchResult.ErrorCode == CharacterSessionUnavailableErrorCode)
            responseStatus = boost::beast::http::status::not_found;
        else if (dispatchResult.ErrorCode == InvalidDestinationErrorCode)
            responseStatus = boost::beast::http::status::unprocessable_entity;
        else if (dispatchResult.ErrorCode == UnsupportedCrossMapMoveErrorCode)
            responseStatus = boost::beast::http::status::unprocessable_entity;
        else if (dispatchResult.ErrorCode == MovementRejectedErrorCode)
            responseStatus = boost::beast::http::status::conflict;

        context.response.result(responseStatus);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, dispatchResult.ErrorCode, dispatchResult.ErrorMessage);
        TC_LOG_DEBUG("server.http.wowtest", "Responding {} {}", context.response.result_int(), dispatchResult.ErrorCode);
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    if (!dispatchResult.State || !dispatchResult.Destination)
    {
        context.response.result(boost::beast::http::status::internal_server_error);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, InternalErrorCode, "WowTest dispatch returned no movement payload.");
        TC_LOG_DEBUG("server.http.wowtest", "Responding 500 internal-error (no movement payload)");
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    context.response.result(boost::beast::http::status::ok);
    context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
    context.response.body() = BuildCharacterMoveSuccessResponse(parseResult.Value, *dispatchResult.State, *dispatchResult.Destination, dispatchResult.Accepted);
    TC_LOG_DEBUG("server.http.wowtest", "Responding 200 character.move");
    return Trinity::Net::Http::RequestHandlerResult::Handled;
}
}
