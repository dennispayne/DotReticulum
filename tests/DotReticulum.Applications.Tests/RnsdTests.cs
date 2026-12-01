using System.Net;
using System.Net.Sockets;
using DotReticulum.Applications.Rnsd;
using DotReticulum.Applications.Runtime;
using DotReticulum.Core;
using DotReticulum.Interfaces;
using DotReticulum.Transport;

namespace DotReticulum.Applications.Tests;

[Trait("Category", "Unit")]
public class RnsdConfigTests
{
    [Fact]
    public void Parse_ReadsTransportLoggingAndInterfaces()
    {
        var config = RnsdConfigParser.Parse("""
            # comment
            [reticulum]
              enable_transport = Yes
              share_instance = No

            [logging]
              loglevel = 6

            [interfaces]
              [[Server]]
                type = TCPServerInterface
                interface_enabled = yes
                listen_ip = 127.0.0.1
                listen_port = 4242   # trailing comment
                mode = gateway

              [[Client]]
                type = TCPClientInterface
                enabled = no
                target_host = example.org
                target_port = 4243

              [[Radio]]
                type = RNodeInterface
                enabled = no
            """);

        Assert.True(config.EnableTransport);
        Assert.Equal(6, config.LogLevel);
        Assert.Equal(3, config.Interfaces.Count);
        var server = config.Interfaces[0];
        Assert.Equal(("Server", RnsdInterfaceType.TcpServer, true, InterfaceMode.Gateway), (server.Name, server.Type, server.Enabled, server.Mode));
        Assert.Equal(4242, server.GetInt("listen_port", 0));
        Assert.False(config.Interfaces[1].Enabled);
        Assert.Equal(RnsdInterfaceType.RNode, config.Interfaces[2].Type);
        Assert.False(config.Interfaces[2].Enabled);
    }

    [Fact]
    public void Parse_DefaultsToNoTransportAndNoticeWithoutLoggingSection()
    {
        var config = RnsdConfigParser.Parse("[reticulum]\n[interfaces]\n");
        Assert.False(config.EnableTransport);
        Assert.Equal(3, config.LogLevel);
        Assert.Empty(config.Interfaces);
    }

    [Theory]
    [InlineData("[interfaces]\n[[X]]\ntype = UnregisteredInterface\nenabled=yes\n")]
    [InlineData("[interfaces]\n[[X]]\nenabled = yes\n")]
    [InlineData("[reticulum]\nenable_transport = maybe\n")]
    [InlineData("[logging]\nloglevel = bad\n")]
    [InlineData("key = value\n")]
    [InlineData("[reticulum\n")]
    public void Parse_RejectsInvalidConfigurations(string text) => Assert.Throws<FormatException>(() => RnsdConfigParser.Parse(text));

    [Fact]
    public void Parse_IgnoresRuntimeAssignedKeysPersistedByUpstreamTools()
    {
        var config = RnsdConfigParser.Parse("""
            [interfaces]
              [[Radio]]
                type = RNodeInterface
                enabled = true
                port = COM8
                frequency = 915000000
                bandwidth = 125000
                spreadingfactor = 8
                codingrate = 5
                txpower = 14
                name = Stale Name
                selected_interface_mode = 1
                configured_bitrate = None
            """);

        var radio = Assert.Single(config.Interfaces);
        Assert.Equal(("Radio", InterfaceMode.Full), (radio.Name, radio.Mode));
        Assert.Null(radio.Get("name"));
        Assert.Throws<FormatException>(() => RnsdConfigParser.Parse("[interfaces]\n[[Radio]]\ntype = RNodeInterface\nenabled = yes\nport = COM8\nnot_a_key = 1\n"));
    }

    [Fact]
    public void ExampleConfig_ParsesAndBuildsInterfaces()
    {
        var config = RnsdConfigParser.Parse(RnsdApp.ExampleConfig);
        Assert.True(config.EnableTransport);
        Assert.NotEmpty(config.Interfaces);
        foreach (var iface in config.Interfaces.Where(i => i.Enabled && i.Type != RnsdInterfaceType.Serial))
            Assert.NotNull(RnsdHost.CreateInterface(iface));
    }
}

[Trait("Category", "Integration")]
public class RnsdAppTests : IDisposable
{
    private readonly string _dir = Path.Combine(Environment.CurrentDirectory, "TestResults", "rnsd-test-" + Guid.NewGuid().ToString("N"));

    public RnsdAppTests() => Directory.CreateDirectory(_dir);

    public void Dispose() => Directory.Delete(_dir, recursive: true);

    private static int FreePort()
    {
        using var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        return ((IPEndPoint)listener.LocalEndpoint).Port;
    }

    private static async Task<TcpClientPacketInterface> ConnectAsync(int port, DateTime deadline)
    {
        while (true)
        {
            var client = new TcpClientPacketInterface("127.0.0.1", port);
            try { await client.StartAsync(CancellationToken.None); return client; }
            catch (Exception) when (DateTime.UtcNow < deadline) { await client.DisposeAsync(); await Task.Delay(50); }
        }
    }

    private static async Task<Packet> ReceiveAnnounceAsync(TcpClientPacketInterface client, byte[]? destinationHash, CancellationToken cancellationToken)
    {
        await foreach (var raw in client.ReceiveAsync(cancellationToken))
        {
            if (Packet.TryParse(raw, out var packet)
                && packet.PacketType == PacketType.Announce
                && (destinationHash is null || packet.DestinationHash.Span.SequenceEqual(destinationHash)))
                return packet;
        }

        throw new EndOfStreamException("TCP client disconnected before receiving the announce.");
    }

    [Fact]
    public async Task Help_PrintsUsageAndExitsZero()
    {
        var output = new StringWriter();
        Assert.Equal(0, await RnsdApp.RunAsync(["--help"], output, new StringWriter(), CancellationToken.None));
        Assert.Contains("--config", output.ToString());
    }

    [Fact]
    public async Task UnknownArgumentAndMissingConfigPath_FailWithoutCreatingConfiguration()
    {
        var error = new StringWriter();
        Assert.Equal(2, await RnsdApp.RunAsync(["--bogus"], new StringWriter(), error, CancellationToken.None));
        var missing = Path.Combine(_dir, "missing");
        Assert.Equal(2, await RnsdApp.RunAsync(["--config"], new StringWriter(), error, CancellationToken.None));
        Assert.False(Directory.Exists(missing));
        Assert.NotEqual("", error.ToString());
    }

    [Fact]
    public async Task Run_RelaysAnnouncesBetweenClients_ShutsDownGracefully_AndPersistsIdentity()
    {
        var port = FreePort();
        File.WriteAllText(Path.Combine(_dir, "config"), $"""
            [reticulum]
              enable_transport = yes
              share_instance = no
            [logging]
              loglevel = 5
            [interfaces]
              [[Server]]
                type = TCPServerInterface
                enabled = yes
                listen_ip = 127.0.0.1
                listen_port = {port}
            """);

        var output = new StringWriter();
        using var stop = new CancellationTokenSource();
        var run = RnsdApp.RunAsync(["--config", _dir], output, new StringWriter(), stop.Token);

        var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(20);
        await using var a = await ConnectAsync(port, deadline);
        await using var b = await ConnectAsync(port, deadline);

        using var receiveCts = new CancellationTokenSource(deadline - DateTime.UtcNow);
        using var readinessIdentity = Identity.Generate();
        var readiness = ReceiveAnnounceAsync(a, null, receiveCts.Token);
        for (var attempt = 0; !readiness.IsCompleted; attempt++)
        {
            var probe = Destination.Create(DestinationType.Single, "dotreticulum", ["tests", "rnsd", $"ready-{attempt}"], readinessIdentity);
            await b.SendAsync(Announce.Create(readinessIdentity, probe).ToArray(), receiveCts.Token);
            await Task.WhenAny(readiness, Task.Delay(TimeSpan.FromMilliseconds(100), receiveCts.Token));
        }
        _ = await readiness;

        var identity = Identity.Generate();
        var destination = Destination.Create(DestinationType.Single, "dotreticulum", ["tests", "rnsd"], identity);
        var receive = ReceiveAnnounceAsync(b, destination.Hash, receiveCts.Token);
        await a.SendAsync(Announce.Create(identity, destination).ToArray(), receiveCts.Token);

        var relayed = await receive;
        Assert.Equal(destination.Hash, relayed.DestinationHash.ToArray());
        Assert.Equal(HeaderType.Header2, relayed.HeaderType);

        await stop.CancelAsync();
        Assert.Equal(0, await run.WaitAsync(TimeSpan.FromSeconds(15)));
        Assert.Contains("rnsd ready", output.ToString());
        Assert.True(File.Exists(Path.Combine(_dir, "storage", "transport_identity")));
    }

    [Fact]
    public async Task WindowsService_StopControlReportsLifecycle_UsesServiceLog_AndPersistsIdentity()
    {
        File.WriteAllText(Path.Combine(_dir, "config"), $"""
            [reticulum]
              shared_instance_type = tcp
              shared_instance_port = {FreePort()}
              instance_control_port = {FreePort()}
            [logging]
              loglevel = 4
            """);
        var api = new SimulatedWindowsServiceControlApi();
        var output = new StringWriter();
        var error = new StringWriter();

        var handled = await Task.Run(() =>
        {
            var result = RnsdWindowsService.TryRun(["--service", "--config", _dir], output, error, out var exitCode, api);
            return (result, exitCode);
        });

        Assert.True(handled.result);
        Assert.Equal(0, handled.exitCode);
        Assert.Equal([RnsdWindowsService.StartPending, RnsdWindowsService.Running, RnsdWindowsService.StopPending, RnsdWindowsService.Stopped], api.States);
        Assert.Contains("rnsd ready", File.ReadAllText(Path.Combine(_dir, "logfile")));
        Assert.True(File.Exists(Path.Combine(_dir, "storage", "transport_identity")));
        Assert.Equal("", output.ToString());
        Assert.Equal("", error.ToString());
    }

    [Fact]
    public async Task WindowsService_FailsStartupWhenAnotherInstanceOwnsSharedEndpoint()
    {
        var port = FreePort();
        File.WriteAllText(Path.Combine(_dir, "config"), $"""
            [reticulum]
              share_instance = yes
              shared_instance_type = tcp
              shared_instance_port = {port}
            """);
        await using var existingOwner = await SharedInstanceSession.OpenAsync(new SharedInstanceOptions { InstancePort = port });
        var api = new SimulatedWindowsServiceControlApi();
        var error = new StringWriter();

        var handled = await Task.Run(() =>
        {
            var result = RnsdWindowsService.TryRun(["--service", "--config", _dir], new StringWriter(), error, out var exitCode, api);
            return (result, exitCode);
        });

        Assert.True(handled.result);
        Assert.Equal(1, handled.exitCode);
        Assert.Equal([RnsdWindowsService.StartPending, RnsdWindowsService.StopPending, RnsdWindowsService.Stopped], api.States);
        Assert.Contains("Could not become the shared-instance owner", error.ToString());
        Assert.False(File.Exists(Path.Combine(_dir, "storage", "transport_identity")));
        Assert.Equal(1066u, api.FinalStatus.Win32ExitCode);
        Assert.Equal(1u, api.FinalStatus.ServiceSpecificExitCode);
        Assert.Equal(0u, api.FinalStatus.ControlsAccepted);
        Assert.Equal(0, api.FinalStatus.Checkpoint);
    }

    [Fact]
    public async Task ServiceFlagOutsideScmKeepsFileLoggingAndGracefulStop()
    {
        File.WriteAllText(Path.Combine(_dir, "config"), "[reticulum]\nshare_instance = no\n[logging]\nloglevel = 4\n");
        var output = new StringWriter();
        var error = new StringWriter();
        using var stop = new CancellationTokenSource();
        var run = RnsdApp.RunAsync(["--service", "--config", _dir], output, error, stop.Token);
        var logPath = Path.Combine(_dir, "logfile");
        var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(15);
        while ((!File.Exists(logPath) || !File.ReadAllText(logPath).Contains("rnsd ready", StringComparison.Ordinal))
            && DateTime.UtcNow < deadline && !run.IsCompleted)
            await Task.Delay(25);
        await stop.CancelAsync();

        Assert.Equal(0, await run.WaitAsync(TimeSpan.FromSeconds(15)));
        Assert.True(File.ReadAllText(logPath).Contains("rnsd ready", StringComparison.Ordinal),
            $"Expected the service log to contain readiness. Output: {output}\nError: {error}\nLog: {File.ReadAllText(logPath)}");
        Assert.True(File.Exists(Path.Combine(_dir, "storage", "transport_identity")));
        Assert.Equal("", output.ToString());
    }

    private sealed class SimulatedWindowsServiceControlApi : IWindowsServiceControlApi
    {
        private readonly ManualResetEventSlim _running = new();
        private readonly ManualResetEventSlim _stopped = new();
        private readonly List<uint> _states = [];
        private WindowsServiceControlHandler? _handler;
        public WindowsServiceStatus FinalStatus { get; private set; }

        public IReadOnlyList<uint> States
        {
            get { lock (_states) return _states.ToArray(); }
        }

        public bool StartDispatcher(string serviceName, WindowsServiceMain serviceMain, out int errorCode)
        {
            errorCode = 0;
            var main = Task.Run(() => serviceMain(0, 0));
            var transition = WaitHandle.WaitAny([_running.WaitHandle, _stopped.WaitHandle], TimeSpan.FromSeconds(15));
            if (transition == 0)
            {
                Assert.NotNull(_handler);
                Assert.Equal(0u, _handler(RnsdWindowsService.StopControl, 0, 0, 0));
            }
            else if (transition == WaitHandle.WaitTimeout)
                throw new TimeoutException("The simulated service did not report RUNNING or STOPPED.");
            if (!_stopped.Wait(TimeSpan.FromSeconds(15)))
                throw new TimeoutException("The simulated service did not report RUNNING or STOPPED.");
            main.GetAwaiter().GetResult();
            return true;
        }

        public nint RegisterHandler(string serviceName, WindowsServiceControlHandler handler, out int errorCode)
        {
            _handler = handler;
            errorCode = 0;
            return 1;
        }

        public bool SetStatus(nint statusHandle, in WindowsServiceStatus status, out int errorCode)
        {
            lock (_states) _states.Add(status.CurrentState);
            if (status.CurrentState == RnsdWindowsService.Running) _running.Set();
            if (status.CurrentState == RnsdWindowsService.Stopped)
            {
                FinalStatus = status;
                _stopped.Set();
            }
            errorCode = 0;
            return true;
        }
    }
}
