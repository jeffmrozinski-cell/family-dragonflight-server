#ifndef TRINITYCORE_WOWTEST_DISPATCH_H
#define TRINITYCORE_WOWTEST_DISPATCH_H

#include "LockedQueue.h"
#include "WowTestProtocol.h"
#include <atomic>
#include <chrono>
#include <functional>
#include <future>
#include <memory>
#include <mutex>
#include <utility>

namespace WowTest
{
class WorldThreadDispatcher
{
public:
    using Task = std::function<DispatchResult()>;

    static constexpr std::chrono::seconds Timeout{ 2 };

    std::future<DispatchResult> Enqueue(Task task)
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        if (_shutdown)
            return MakeReadyFuture(MakeShutdownResult());

        QueuedTask queuedTask;
        queuedTask.Task = std::move(task);
        queuedTask.Promise = std::make_shared<std::promise<DispatchResult>>();
        std::future<DispatchResult> future = queuedTask.Promise->get_future();
        _queue.add(queuedTask);
        return future;
    }

    void Process()
    {
        QueuedTask queuedTask;
        while (_queue.next(queuedTask))
            CompleteQueuedTask(queuedTask);
    }

    void Shutdown()
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        _shutdown = true;

        QueuedTask queuedTask;
        while (_queue.next(queuedTask))
            CompletePromise(queuedTask, MakeShutdownResult());
    }

private:
    struct QueuedTask
    {
        Task Task;
        std::shared_ptr<std::promise<DispatchResult>> Promise;
    };

    static std::future<DispatchResult> MakeReadyFuture(DispatchResult result)
    {
        std::promise<DispatchResult> promise;
        std::future<DispatchResult> future = promise.get_future();
        promise.set_value(std::move(result));
        return future;
    }

    static DispatchResult MakeShutdownResult()
    {
        return MakeErrorResult(InternalErrorCode, "WowTest dispatch is shutting down.");
    }

    static DispatchResult MakeErrorResult(std::string_view errorCode, std::string_view errorMessage)
    {
        DispatchResult result;
        result.Success = false;
        result.ErrorCode = errorCode;
        result.ErrorMessage = errorMessage;
        return result;
    }

    static void CompletePromise(QueuedTask& queuedTask, DispatchResult result)
    {
        if (queuedTask.Promise)
            queuedTask.Promise->set_value(std::move(result));
    }

    void CompleteQueuedTask(QueuedTask& queuedTask)
    {
        if (!queuedTask.Promise)
            return;

        try
        {
            if (queuedTask.Task)
                queuedTask.Promise->set_value(queuedTask.Task());
            else
                queuedTask.Promise->set_value(MakeErrorResult(InternalErrorCode, "WowTest dispatch task was empty."));
        }
        catch (...)
        {
            queuedTask.Promise->set_value(MakeErrorResult(InternalErrorCode, "WowTest dispatch failed on the world thread."));
        }
    }

    LockedQueue<QueuedTask> _queue;
    std::mutex _stateLock;
    bool _shutdown = false;
};
}

#endif // TRINITYCORE_WOWTEST_DISPATCH_H