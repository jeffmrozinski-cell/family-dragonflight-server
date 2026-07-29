#include "tc_catch2.h"

#include "WowTestDispatch.h"
#include <atomic>
#include <chrono>
#include <future>

TEST_CASE("WowTest world dispatch queue", "[WowTest]")
{
    SECTION("timeout remains two seconds")
    {
        REQUIRE(WowTest::WorldThreadDispatcher::Timeout == std::chrono::seconds(2));
    }

    SECTION("queued work executes only when processed")
    {
        WowTest::WorldThreadDispatcher dispatcher;
        std::atomic<uint32> executionCount = 0;

        std::future<WowTest::DispatchResult> future = dispatcher.Enqueue([&executionCount]()
        {
            ++executionCount;
            WowTest::DispatchResult result;
            result.Success = true;
            result.State = WowTest::CharacterState{ .CharacterGuid = 1, .CharacterName = "Tester" };
            return result;
        });

        REQUIRE(future.wait_for(std::chrono::milliseconds(0)) == std::future_status::timeout);
        REQUIRE(executionCount == 0);

        dispatcher.Process();

        REQUIRE(future.wait_for(std::chrono::milliseconds(0)) == std::future_status::ready);
        WowTest::DispatchResult result = future.get();
        REQUIRE(result.Success);
        REQUIRE(executionCount == 1);
        REQUIRE(result.State.has_value());
        REQUIRE(result.State->CharacterGuid == 1);
        REQUIRE(result.State->CharacterName == "Tester");
    }

    SECTION("worker exception becomes internal error")
    {
        WowTest::WorldThreadDispatcher dispatcher;

        std::future<WowTest::DispatchResult> future = dispatcher.Enqueue([]() -> WowTest::DispatchResult
        {
            throw std::runtime_error("boom");
        });

        dispatcher.Process();

        WowTest::DispatchResult result = future.get();
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InternalErrorCode);
    }

    SECTION("shutdown releases pending waits")
    {
        WowTest::WorldThreadDispatcher dispatcher;

        std::future<WowTest::DispatchResult> future = dispatcher.Enqueue([]() -> WowTest::DispatchResult
        {
            WowTest::DispatchResult result;
            result.Success = true;
            return result;
        });

        dispatcher.Shutdown();

        REQUIRE(future.wait_for(std::chrono::milliseconds(0)) == std::future_status::ready);
        WowTest::DispatchResult result = future.get();
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InternalErrorCode);
    }

    SECTION("enqueue after shutdown returns immediate shutdown error")
    {
        WowTest::WorldThreadDispatcher dispatcher;
        dispatcher.Shutdown();

        std::future<WowTest::DispatchResult> future = dispatcher.Enqueue([]() -> WowTest::DispatchResult
        {
            WowTest::DispatchResult result;
            result.Success = true;
            return result;
        });

        REQUIRE(future.wait_for(std::chrono::milliseconds(0)) == std::future_status::ready);
        WowTest::DispatchResult result = future.get();
        REQUIRE_FALSE(result.Success);
        REQUIRE(result.ErrorCode == WowTest::InternalErrorCode);
    }

    SECTION("no raw player pointer is required")
    {
        static_assert(std::is_same_v<WowTest::WorldThreadDispatcher::Task, std::function<WowTest::DispatchResult()>>);
        SUCCEED();
    }
}