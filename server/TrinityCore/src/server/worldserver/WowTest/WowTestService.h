#ifndef TRINITYCORE_WOWTEST_SERVICE_H
#define TRINITYCORE_WOWTEST_SERVICE_H

#include "HttpService.h"
#include "HttpSocket.h"
#include "WowTest/WowTestProtocol.h"
#include <string>

namespace WowTest
{
class WowTestService;

class WowTestHttpSession : public Trinity::Net::Http::Socket<WowTestHttpSession>
{
public:
    explicit WowTestHttpSession(boost::asio::ip::tcp::socket&& socket);

    void Start() override;
    Trinity::Net::Http::RequestHandlerResult RequestHandler(Trinity::Net::Http::RequestContext& context) override;

protected:
    void OnClose() override;

    std::shared_ptr<Trinity::Net::Http::SessionState> ObtainSessionState(Trinity::Net::Http::RequestContext& /*context*/) const override
    {
        return {};
    }
};

class WowTestService : public Trinity::Net::Http::HttpService<WowTestHttpSession>
{
public:
    WowTestService();

    static WowTestService* GetActive();
    static void SetActive(WowTestService* service);

    bool StartControlPlane(Trinity::Asio::IoContext& ioContext, std::string const& bindAddress, uint16 port, std::string token, uint64 allowedCharacterGuid);
    void StopNetwork() override;

    std::string const& GetToken() const { return _token; }
    uint64 GetAllowedCharacterGuid() const { return _allowedCharacterGuid; }

    Trinity::Net::Http::RequestHandlerResult HandleRequest(std::shared_ptr<WowTestHttpSession> session, Trinity::Net::Http::RequestContext& context);

private:
    static DispatchResult ExecuteCharacterMove(Request const& request, uint64 allowedCharacterGuid);

    std::string _token;
    uint64 _allowedCharacterGuid;
};
}

#endif // TRINITYCORE_WOWTEST_SERVICE_H
