#include "WowTestConfig.h"

#include "IpAddress.h"
#include <boost/asio/ip/tcp.hpp>
#include <cctype>
#include <string>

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

Optional<int64> ParseInteger(std::string_view text)
{
    text = TrimAsciiWhitespace(text);
    if (text.empty())
        return {};

    std::string value(text);
    std::size_t parsed = 0;

    try
    {
        int64 result = std::stoll(value, &parsed, 10);
        if (parsed != value.length())
            return {};

        return result;
    }
    catch (...)
    {
        return {};
    }
}
}

Optional<uint16> ParsePort(std::string_view text)
{
    Optional<int64> value = ParseInteger(text);
    if (!value || *value < 1 || *value > 65535)
        return {};

    return uint16(*value);
}

Optional<uint64> ParseAllowedCharacterGuid(std::string_view text)
{
    text = TrimAsciiWhitespace(text);
    if (text.empty())
        return uint64(0);

    Optional<int64> value = ParseInteger(text);
    if (!value || *value < 0)
        return {};

    return uint64(*value);
}

Optional<boost::asio::ip::address> ResolveLoopbackBindAddress(Trinity::Asio::IoContext& ioContext, std::string_view bindAddress)
{
    bindAddress = TrimAsciiWhitespace(bindAddress);
    if (bindAddress.empty())
        return {};

    boost::system::error_code error;
    boost::asio::ip::address address = boost::asio::ip::make_address(std::string(bindAddress), error);
    if (!error)
        return address.is_loopback() ? Optional<boost::asio::ip::address>(address) : Optional<boost::asio::ip::address>{};

    boost::asio::ip::tcp::resolver resolver(ioContext);
    boost::asio::ip::tcp::resolver::results_type results = resolver.resolve(std::string(bindAddress), "0", boost::asio::ip::resolver_base::all_matching, error);
    if (error)
        return {};

    for (auto const& entry : results)
        if (entry.endpoint().address().is_loopback())
            return entry.endpoint().address();

    return {};
}

ValidationResult ValidateConfig(Trinity::Asio::IoContext& ioContext, ConfigInput const& input)
{
    ValidationResult result;
    result.Value.Enabled = input.Enabled;

    if (!input.Enabled)
    {
        result.Success = true;
        return result;
    }

    if (input.Token.empty())
    {
        result.ErrorMessage = "WowTest.Token must be nonempty when WowTest.Enable = 1.";
        return result;
    }

    Optional<boost::asio::ip::address> bindAddress = ResolveLoopbackBindAddress(ioContext, input.BindAddress);
    if (!bindAddress)
    {
        result.ErrorMessage = "WowTest.BindAddress must resolve to a loopback address when WowTest.Enable = 1.";
        return result;
    }

    Optional<uint16> port = ParsePort(input.PortText);
    if (!port)
    {
        result.ErrorMessage = "WowTest.Port must be an integer in the range 1..65535 when WowTest.Enable = 1.";
        return result;
    }

    Optional<uint64> allowedGuid = ParseAllowedCharacterGuid(input.AllowedCharacterGuidText);
    if (!allowedGuid)
    {
        result.ErrorMessage = "WowTest.AllowedCharacterGuid must be a nonnegative integer when WowTest.Enable = 1.";
        return result;
    }

    result.Success = true;
    result.Value.BindAddress = *bindAddress;
    result.Value.Port = *port;
    result.Value.Token = input.Token;
    result.Value.AllowedCharacterGuid = *allowedGuid;
    return result;
}
}
