#include "WowTestService.h"

#include "Configuration/Config.h"
#include "WowTest/WowTestConfig.h"
#include "Util.h"
#include <boost/beast/http/field.hpp>

namespace WowTest
{
namespace
{
WowTestService* ActiveService = nullptr;
}

WowTestHttpSession::WowTestHttpSession(boost::asio::ip::tcp::socket&& socket)
    : Trinity::Net::Http::Socket<WowTestHttpSession>(std::move(socket))
{
}

void WowTestHttpSession::Start()
{
    this->ResetHttpParser();
    this->AsyncRead();
}

Trinity::Net::Http::RequestHandlerResult WowTestHttpSession::RequestHandler(Trinity::Net::Http::RequestContext& context)
{
    WowTestService* service = WowTestService::GetActive();
    if (!service)
        return Trinity::Net::Http::RequestHandlerResult::Error;

    return service->HandleRequest(this->shared_from_this(), context);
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
    if (!HttpService::StartNetwork(ioContext, bindAddress, port, 1))
        return false;

    _token = std::move(token);
    _allowedCharacterGuid = allowedCharacterGuid;

    RegisterHandler(boost::beast::http::verb::post, Route, [this](std::shared_ptr<WowTestHttpSession> session, Trinity::Net::Http::RequestContext& context)
    {
        return HandleRequest(std::move(session), context);
    }, Trinity::Net::Http::RequestHandlerFlag::DoNotLogRequestContent);

    SetActive(this);
    return true;
}

void WowTestService::StopNetwork()
{
    SetActive(nullptr);
    HttpService::StopNetwork();
}

Trinity::Net::Http::RequestHandlerResult WowTestService::HandleRequest(std::shared_ptr<WowTestHttpSession> /*session*/, Trinity::Net::Http::RequestContext& context)
{
    if (!IsExactJsonContentType(context.request[boost::beast::http::field::content_type]))
    {
        context.response.result(boost::beast::http::status::unsupported_media_type);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.body() = BuildErrorResponse({}, {}, "invalid-content-type", "Content-Type must be application/json.");
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    if (context.request.body().size() > MaxRequestBodyBytes)
    {
        context.response.result(boost::beast::http::status::payload_too_large);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.body() = BuildErrorResponse({}, {}, "request-too-large", "Request body exceeds the configured limit.");
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    ParseResult parseResult = ParseRequestBody(context.request.body());
    if (!parseResult.Success)
    {
        context.response.result(parseResult.ErrorCode == "malformed-json" ? boost::beast::http::status::bad_request : boost::beast::http::status::unprocessable_entity);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, parseResult.ErrorCode, parseResult.ErrorMessage);
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    Optional<std::string> bearerToken = ExtractBearerToken(context.request[boost::beast::http::field::authorization]);
    if (!bearerToken || *bearerToken != _token)
    {
        context.response.result(boost::beast::http::status::unauthorized);
        context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
        context.response.set(boost::beast::http::field::www_authenticate, "Bearer");
        context.response.body() = BuildErrorResponse(parseResult.SafeRequestId, parseResult.SafeOperation, "invalid-authentication", "Authorization must be exactly Bearer <configured token>.");
        return Trinity::Net::Http::RequestHandlerResult::Handled;
    }

    context.response.result(boost::beast::http::status::ok);
    context.response.set(boost::beast::http::field::content_type, "application/json;charset=utf-8");
    context.response.body() = BuildHealthSuccessResponse(parseResult.Value);
    return Trinity::Net::Http::RequestHandlerResult::Handled;
}
}
