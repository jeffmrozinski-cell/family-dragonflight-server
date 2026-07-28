#include "tc_catch2.h"

#include "WowTestConfig.h"

TEST_CASE("WowTest config parsing helpers", "[WowTest]")
{
    SECTION("port parser accepts valid range")
    {
        REQUIRE(WowTest::ParsePort("8787").has_value());
        REQUIRE(WowTest::ParsePort("8787").value() == 8787);
        REQUIRE_FALSE(WowTest::ParsePort("0").has_value());
        REQUIRE_FALSE(WowTest::ParsePort("65536").has_value());
    }

    SECTION("allowed guid parser accepts zero and positive values")
    {
        REQUIRE(WowTest::ParseAllowedCharacterGuid("0").has_value());
        REQUIRE(WowTest::ParseAllowedCharacterGuid("0").value() == 0);
        REQUIRE(WowTest::ParseAllowedCharacterGuid("123").value() == 123);
        REQUIRE_FALSE(WowTest::ParseAllowedCharacterGuid("-1").has_value());
    }
}
