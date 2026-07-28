#ifndef TRINITYCORE_WOWTEST_CONFIG_H
#define TRINITYCORE_WOWTEST_CONFIG_H

#include "AsioHacksFwd.h"
#include "Asio/IoContext.h"
#include "Define.h"
#include "Optional.h"
#include <boost/asio/ip/address.hpp>
#include <cstdint>
#include <string>
#include <string_view>

namespace WowTest
{
constexpr uint32 SchemaVersion = 1;
constexpr std::size_t MaxRequestBodyBytes = 4096;

struct ConfigInput
{
    bool Enabled = false;
    std::string BindAddress;
    std::string PortText;
    std::string Token;
    std::string AllowedCharacterGuidText;
};

struct ConfigValue
{
    bool Enabled = false;
    boost::asio::ip::address BindAddress;
    uint16 Port = 0;
    std::string Token;
    uint64 AllowedCharacterGuid = 0;
};

struct ValidationResult
{
    bool Success = false;
    std::string ErrorMessage;
    ConfigValue Value;
};

TC_SHARED_API Optional<uint16> ParsePort(std::string_view text);
TC_SHARED_API Optional<uint64> ParseAllowedCharacterGuid(std::string_view text);
TC_SHARED_API Optional<boost::asio::ip::address> ResolveLoopbackBindAddress(Trinity::Asio::IoContext& ioContext, std::string_view bindAddress);
TC_SHARED_API ValidationResult ValidateConfig(Trinity::Asio::IoContext& ioContext, ConfigInput const& input);
}

#endif // TRINITYCORE_WOWTEST_CONFIG_H
