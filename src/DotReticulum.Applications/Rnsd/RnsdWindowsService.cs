using System.ComponentModel;
using System.Runtime.InteropServices;

namespace DotReticulum.Applications.Rnsd;

internal sealed class RnsdWindowsService
{
    internal const uint StopControl = 0x00000001;
    internal const uint ShutdownControl = 0x00000005;
    internal const uint StartPending = 0x00000002;
    internal const uint StopPending = 0x00000003;
    internal const uint Running = 0x00000004;
    internal const uint Stopped = 0x00000001;
    private const uint OwnProcess = 0x00000010;
    private const uint AcceptStop = 0x00000001;
    private const uint AcceptShutdown = 0x00000004;
    private const int ErrorFailedServiceControllerConnect = 1063;
    private const uint ErrorServiceSpecific = 1066;

    private readonly string[] _args;
    private readonly TextWriter _output;
    private readonly TextWriter _error;
    private readonly IWindowsServiceControlApi _api;
    private readonly CancellationTokenSource _stop = new();
    private readonly WindowsServiceControlHandler _controlHandler;
    private nint _statusHandle;
    private int _stopping;
    private int _exitCode;

    private RnsdWindowsService(string[] args, TextWriter output, TextWriter error, IWindowsServiceControlApi api)
    {
        _args = args;
        _output = output;
        _error = error;
        _api = api;
        _controlHandler = ControlHandler;
    }

    internal static bool TryRun(string[] args, TextWriter output, TextWriter error, out int exitCode,
        IWindowsServiceControlApi? api = null)
    {
        exitCode = 0;
        if (!OperatingSystem.IsWindows() && api is null) return false;

        var service = new RnsdWindowsService(args, output, error, api ?? WindowsServiceControlApi.Instance);
        if (service._api.StartDispatcher("rnsd", service.ServiceMain, out var errorCode))
        {
            exitCode = service._exitCode;
            return true;
        }

        if (errorCode == ErrorFailedServiceControllerConnect) return false;

        error.WriteLine($"rnsd: could not connect to the Windows Service Control Manager: {new Win32Exception(errorCode).Message}");
        exitCode = 1;
        return true;
    }

    private void ServiceMain(uint argumentCount, nint arguments)
    {
        try
        {
            _statusHandle = _api.RegisterHandler("rnsd", _controlHandler, out var errorCode);
            if (_statusHandle == 0)
            {
                WriteDiagnostic($"rnsd: could not register the Windows service control handler: {new Win32Exception(errorCode).Message}");
                _exitCode = 1;
                return;
            }

            Report(StartPending, 0, 10_000);
            _exitCode = RnsdApp.RunForWindowsServiceAsync(
                _args,
                _output,
                _error,
                _stop.Token,
                () => Report(Running, AcceptStop | AcceptShutdown, 0)).GetAwaiter().GetResult();
        }
        catch (Exception ex)
        {
            WriteDiagnostic($"rnsd: Windows service failed: {ex.Message}");
            _exitCode = 1;
        }
        finally
        {
            try
            {
                if (Volatile.Read(ref _stopping) == 0) Report(StopPending, 0, 10_000);
                Report(Stopped, 0, 0, _exitCode);
            }
            catch (Exception ex) { WriteDiagnostic($"rnsd: failed to report Windows service shutdown: {ex.Message}"); }
            _stop.Dispose();
        }
    }

    private uint ControlHandler(uint control, uint eventType, nint eventData, nint context)
    {
        if (control is not (StopControl or ShutdownControl)) return 0;
        if (Interlocked.Exchange(ref _stopping, 1) == 0)
        {
            try
            {
                Report(StopPending, 0, 10_000);
                _stop.Cancel();
            }
            catch (Exception ex) { WriteDiagnostic($"rnsd: error handling Windows service stop: {ex.Message}"); }
        }
        return 0;
    }

    private void Report(uint state, uint acceptedControls, uint waitHint, int serviceSpecificExitCode = 0)
    {
        if (_statusHandle == 0) return;
        var status = new WindowsServiceStatus(OwnProcess, state, acceptedControls,
            serviceSpecificExitCode == 0 ? 0u : ErrorServiceSpecific, (uint)serviceSpecificExitCode,
            state is StartPending or StopPending ? 1 : 0, (int)waitHint);
        if (!_api.SetStatus(_statusHandle, in status, out var errorCode))
            WriteDiagnostic($"rnsd: could not update Windows service status: {new Win32Exception(errorCode).Message}");
    }

    private void WriteDiagnostic(string message)
    {
        try { _error.WriteLine(message); }
        catch (Exception ex) { System.Diagnostics.Trace.TraceError("rnsd service diagnostic failed: {0}; message: {1}", ex, message); }
    }
}

internal interface IWindowsServiceControlApi
{
    bool StartDispatcher(string serviceName, WindowsServiceMain serviceMain, out int errorCode);
    nint RegisterHandler(string serviceName, WindowsServiceControlHandler handler, out int errorCode);
    bool SetStatus(nint statusHandle, in WindowsServiceStatus status, out int errorCode);
}

[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
internal struct WindowsServiceStatus(
    uint serviceType,
    uint currentState,
    uint controlsAccepted,
    uint win32ExitCode,
    uint serviceSpecificExitCode,
    int checkpoint,
    int waitHint)
{
    public uint ServiceType = serviceType;
    public uint CurrentState = currentState;
    public uint ControlsAccepted = controlsAccepted;
    public uint Win32ExitCode = win32ExitCode;
    public uint ServiceSpecificExitCode = serviceSpecificExitCode;
    public int Checkpoint = checkpoint;
    public int WaitHint = waitHint;
}

[UnmanagedFunctionPointer(CallingConvention.Winapi)]
internal delegate void WindowsServiceMain(uint argumentCount, nint arguments);

[UnmanagedFunctionPointer(CallingConvention.Winapi)]
internal delegate uint WindowsServiceControlHandler(uint control, uint eventType, nint eventData, nint context);

internal sealed class WindowsServiceControlApi : IWindowsServiceControlApi
{
    internal static WindowsServiceControlApi Instance { get; } = new();

    private WindowsServiceControlApi() { }

    public bool StartDispatcher(string serviceName, WindowsServiceMain serviceMain, out int errorCode)
    {
        var table = new[]
        {
            new ServiceTableEntry { ServiceName = serviceName, ServiceMain = serviceMain },
            new ServiceTableEntry()
        };
        var succeeded = Native.StartServiceCtrlDispatcherW(table);
        errorCode = succeeded ? 0 : Marshal.GetLastWin32Error();
        return succeeded;
    }

    public nint RegisterHandler(string serviceName, WindowsServiceControlHandler handler, out int errorCode)
    {
        var handle = Native.RegisterServiceCtrlHandlerExW(serviceName, handler, 0);
        errorCode = handle == 0 ? Marshal.GetLastWin32Error() : 0;
        return handle;
    }

    public bool SetStatus(nint statusHandle, in WindowsServiceStatus status, out int errorCode)
    {
        var value = status;
        var succeeded = Native.SetServiceStatus(statusHandle, ref value);
        errorCode = succeeded ? 0 : Marshal.GetLastWin32Error();
        return succeeded;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct ServiceTableEntry
    {
        [MarshalAs(UnmanagedType.LPWStr)]
        public string? ServiceName;
        public WindowsServiceMain? ServiceMain;
    }

    private static class Native
    {
        [DllImport("advapi32.dll", EntryPoint = "StartServiceCtrlDispatcherW", SetLastError = true, CharSet = CharSet.Unicode)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool StartServiceCtrlDispatcherW([In] ServiceTableEntry[] serviceStartTable);

        [DllImport("advapi32.dll", EntryPoint = "RegisterServiceCtrlHandlerExW", SetLastError = true, CharSet = CharSet.Unicode)]
        internal static extern nint RegisterServiceCtrlHandlerExW(string serviceName, WindowsServiceControlHandler handler, nint context);

        [DllImport("advapi32.dll", EntryPoint = "SetServiceStatus", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool SetServiceStatus(nint statusHandle, ref WindowsServiceStatus status);
    }
}
