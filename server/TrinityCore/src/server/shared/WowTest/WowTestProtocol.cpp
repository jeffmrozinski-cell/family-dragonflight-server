#include "WowTestProtocol.h"

#include <rapidjson/document.h>
#include <rapidjson/stringbuffer.h>
#include <rapidjson/writer.h>
#include <cctype>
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
        result.ErrorCode = "invalid-request";
        result.ErrorMessage = "Request body must be a JSON object.";
        return result;
    }

    if (document.MemberCount() != 3)
    {
        result.ErrorCode = "invalid-request";
        result.ErrorMessage = "Request body must contain exactly schemaVersion, requestId, and operation.";
        return result;
    }

    auto schemaVersion = document.FindMember("schemaVersion");
    auto requestId = document.FindMember("requestId");
    auto operation = document.FindMember("operation");

    if (schemaVersion == document.MemberEnd() || requestId == document.MemberEnd() || operation == document.MemberEnd())
    {
        result.ErrorCode = "invalid-request";
        result.ErrorMessage = "Request body is missing one or more required fields.";
        return result;
    }

    if (!schemaVersion->value.IsUint())
    {
        result.ErrorCode = "invalid-request";
        result.ErrorMessage = "schemaVersion must be an unsigned integer.";
        return result;
    }

    if (!requestId->value.IsString() || requestId->value.GetStringLength() == 0)
    {
        result.ErrorCode = "invalid-request";
        result.ErrorMessage = "requestId must be a nonempty string.";
        return result;
    }

    if (!operation->value.IsString() || operation->value.GetStringLength() == 0)
    {
        result.ErrorCode = "invalid-request";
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
        result.ErrorCode = "unsupported-schema-version";
        result.ErrorMessage = "Only schemaVersion 1 is supported.";
        return result;
    }

    if (result.Value.Operation != HealthOperation)
    {
        result.ErrorCode = "unknown-operation";
        result.ErrorMessage = "Unsupported operation requested.";
        return result;
    }

    result.Success = true;
    return result;
}

std::string BuildHealthSuccessResponse(Request const& request)
{
    return SerializeResponse(request.RequestId, request.Operation, true, "worldserver", "ready", {}, {});
}

std::string BuildErrorResponse(Optional<std::string> requestId, Optional<std::string> operation, std::string_view errorCode, std::string_view errorMessage)
{
    return SerializeResponse(std::move(requestId), std::move(operation), false, {}, {}, errorCode, errorMessage);
}
}
