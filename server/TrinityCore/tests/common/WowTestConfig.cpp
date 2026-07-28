#include "tc_catch2.h"

#include "WowTestConfig.h"
#include <boost/asio/io_context.hpp>

TEST_CASE("WowTest config validation", "[WowTest]")
{
    Trinity::Asio::IoContext ioContext;

    SECTION("disabled configuration accepts empty token")
    {
        WowTest::ConfigInput input;
        input.Enabled = false;
        input.Token = "";

        WowTest::ValidationResult result = WowTest::ValidateConfig(ioContext, input);
        REQUIRE(result.Success);
    }

    SECTION("enabled configuration rejects empty token")
    {
        WowTest::ConfigInput input;
        input.Enabled = true;
        input.BindAddress = "127.0.0.1";
        input.PortText = "8787";
        input.Token = "";
        input.AllowedCharacterGuidText = "0";

        WowTest::ValidationResult result = WowTest::ValidateConfig(ioContext, input);
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorMessage.find("WowTest.Token") != std::string::npos);
    }

    SECTION("enabled configuration rejects non-loopback bind")
    {
        WowTest::ConfigInput input;
        input.Enabled = true;
        input.BindAddress = "8.8.8.8";
        input.PortText = "8787";
        input.Token = "secret";
        input.AllowedCharacterGuidText = "0";

        WowTest::ValidationResult result = WowTest::ValidateConfig(ioContext, input);
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorMessage.find("loopback") != std::string::npos);
    }

    SECTION("enabled configuration rejects invalid port")
    {
        WowTest::ConfigInput input;
        input.Enabled = true;
        input.BindAddress = "127.0.0.1";
        input.PortText = "70000";
        input.Token = "secret";
        input.AllowedCharacterGuidText = "0";

        WowTest::ValidationResult result = WowTest::ValidateConfig(ioContext, input);
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorMessage.find("WowTest.Port") != std::string::npos);
    }

    SECTION("valid enabled configuration succeeds")
    {
        WowTest::ConfigInput input;
        input.Enabled = true;
        input.BindAddress = "127.0.0.1";
        input.PortText = "8787";
        input.Token = "secret";
        input.AllowedCharacterGuidText = "0";

        WowTest::ValidationResult result = WowTest::ValidateConfig(ioContext, input);
        REQUIRE(result.Success);
        REQUIRE(result.Value.BindAddress.is_loopback());
        REQUIRE(result.Value.Port == 8787);
        REQUIRE(result.Value.Token == "secret");
        REQUIRE(result.Value.AllowedCharacterGuid == 0);
    }
}
