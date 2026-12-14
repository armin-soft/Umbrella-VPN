#ifndef UMBRELLA_WINHTTP_CLIENT_H_
#define UMBRELLA_WINHTTP_CLIENT_H_

#include <cstdint>
#include <map>
#include <string>

namespace umbrella {

struct WinHttpRequestSpec {
  std::string method = "GET";
  std::string url;
  std::map<std::string, std::string> headers;
  std::string body;
  int timeout_ms = 15000;
  bool use_system_proxy = false;
};

struct WinHttpResponseData {
  bool ok = false;
  int status_code = 0;
  uint32_t win_error = 0;
  std::string content_type;
  std::string body;
  std::string error;
};

WinHttpResponseData PerformWinHttpRequest(const WinHttpRequestSpec& spec);

bool ResetWinHttpProxyFast();

}  // namespace umbrella

#endif  // UMBRELLA_WINHTTP_CLIENT_H_
