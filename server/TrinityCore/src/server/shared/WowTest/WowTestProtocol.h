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
constexpr std::string_view JsonContentType = "application/json";
constexpr std::string_view BearerPrefix = "Bearer ";

struct Request
{
    uint32 SchemaVersion = 0;
    std::string RequestId;
    std::string Operation;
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
TC_SHARED_API std::string BuildHealthSuccessResponse(Request const& request);
TC_SHARED_API std::string BuildErrorResponse(Optional<std::string> requestId, Optional<std::string> operation, std::string_view errorCode, std::string_view errorMessage);
}

#endif // TRINITYCORE_WOWTEST_PROTOCOL_H
