package ir.umbrella.vpn;

import ir.umbrella.vpn.IServiceCallback;

interface IService {
    int getStatus();
    String getLastError();
    void registerCallback(in IServiceCallback callback);
    oneway void unregisterCallback(in IServiceCallback callback);
}
