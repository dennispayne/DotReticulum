using System.Collections.Concurrent;
using System.Net;
using System.Net.Sockets;
using System.Runtime.CompilerServices;
using DotReticulum.Applications.Rnsd;
using DotReticulum.Applications.Runtime;
using DotReticulum.Core;

namespace DotReticulum.Applications.Tests;

// RNS 1.5.7 a29bfb51c468945c96a1ee22cae0114e993e2391: Reticulum.py:692-694 parses panic_on_interface_error with
// as_bool; TCPInterface.py:450-454 and the serial-family read loops call RNS.panic() (os._exit(255)) when enabled.
[Trait("Category", "Integration")]
public sealed class PanicOnInterfaceErrorTests
{
    [Theory]
    [InlineData("", false)]
    [InlineData("panic_on_interface_error = No", false)]
    [InlineData("panic_on_interface_error = off", false)]
    [InlineData("panic_on_interface_error = 0", false)]
    [InlineData("panic_on_interface_error = yes", true)]
    [InlineData("panic_on_interface_error = True", true)]
    public void ParsesUpstreamBooleanSpellings(string setting, bool expected) =>
        Assert.Equal(expected, RnsdConfigParser.Parse($"[reticulum]\n{setting}\n").PanicOnInterfaceError);

    [Fact]
    public void RejectsNonBooleanValue() =>
        Assert.Contains("panic_on_interface_error",
            Assert.Throws<FormatException>(() => RnsdConfigParser.Parse("[reticulum]\npanic_on_interface_error = sometimes\n")).Message);

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task TcpClientReconnectExhaustionPanicsOnlyWhenEnabled(bool panic)
    {
        var root = NewRoot();
        var port = ClosedPort();
        var logs = new ConcurrentQueue<string>();
        var tornDown = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var exits = new ConcurrentQueue<int>();
        try
        {
            var config = RnsdConfigParser.Parse($"""
                [reticulum]
                share_instance = no
                panic_on_interface_error = {(panic ? "yes" : "no")}
                [interfaces]
                [[Unreachable]]
                type = TCPClientInterface
                enabled = yes
                target_host = 127.0.0.1
                target_port = {port}
                max_reconnect_tries = 0
                """);
            await using var host = RnsdHost.Create(config, Path.Combine(root, "transport_identity"), (_, message) =>
            {
                logs.Enqueue(message);
                if (message.Contains("is being torn down", StringComparison.Ordinal)) tornDown.TrySetResult();
            });
            host.ProcessTerminator = exits.Enqueue;
            await host.StartAsync(CancellationToken.None);
            await tornDown.Task.WaitAsync(TimeSpan.FromSeconds(20));
            Assert.Contains(logs, line => line.Contains("Unreachable", StringComparison.Ordinal)
                && line.Contains("Restart Reticulum to attempt to open this interface again.", StringComparison.Ordinal));
            if (panic) Assert.Equal([255], exits);
            else Assert.Empty(exits);
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [Fact]
    public async Task OwnedFailureReporterPanicsButNotAfterDetachOrShutdown()
    {
        var root = NewRoot();
        var bearers = new ConcurrentQueue<FailingBearer>();
        var registry = new InterfaceFactoryRegistry();
        registry.Register("PanicTest", [], _ => { var bearer = new FailingBearer(); bearers.Enqueue(bearer); return bearer; });
        var exits = new ConcurrentQueue<int>();
        var logs = new ConcurrentQueue<string>();
        try
        {
            var config = RnsdConfigParser.Parse("""
                [reticulum]
                share_instance = no
                panic_on_interface_error = yes
                [interfaces]
                [[Device]]
                type = PanicTest
                enabled = yes
                """, registry);
            var host = RnsdHost.Create(config, Path.Combine(root, "transport_identity"), (_, message) => logs.Enqueue(message), registry);
            host.ProcessTerminator = exits.Enqueue;
            await host.StartAsync(CancellationToken.None);
            Assert.True(bearers.TryDequeue(out var first));
            first.Fail(recovering: true);
            Assert.Equal([255], exits);
            Assert.Contains(logs, line => line.Contains("Device", StringComparison.Ordinal)
                && line.EndsWith("experienced an unrecoverable error and is now offline.", StringComparison.Ordinal));
            Assert.DoesNotContain(logs, line => line.Contains("reconnect the interface periodically", StringComparison.Ordinal));

            Assert.True(await host.DetachInterfaceAsync("Device"));
            first.Fail(recovering: false);
            Assert.True(await host.AttachInterfaceAsync("Device"));
            Assert.True(bearers.TryDequeue(out var second));
            await host.DisposeAsync();
            second.Fail(recovering: false);
            Assert.Equal([255], exits);
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [Fact]
    public async Task RecoveringFailureWithoutPanicLogsReconnectAndContinues()
    {
        var root = NewRoot();
        var bearer = new FailingBearer();
        var registry = new InterfaceFactoryRegistry();
        registry.Register("PanicTest", [], _ => bearer);
        var exits = new ConcurrentQueue<int>();
        var logs = new ConcurrentQueue<string>();
        try
        {
            var config = RnsdConfigParser.Parse("""
                [reticulum]
                share_instance = no
                [interfaces]
                [[Device]]
                type = PanicTest
                enabled = yes
                """, registry);
            await using var host = RnsdHost.Create(config, Path.Combine(root, "transport_identity"), (_, message) => logs.Enqueue(message), registry);
            host.ProcessTerminator = exits.Enqueue;
            await host.StartAsync(CancellationToken.None);
            bearer.Fail(recovering: true);
            Assert.Empty(exits);
            Assert.Contains(logs, line => line == "Reticulum will attempt to reconnect the interface periodically.");
            Assert.Single(host.Interfaces);
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [Fact]
    public async Task TcpServerChildDisconnectDoesNotPanic()
    {
        var root = NewRoot();
        var port = ClosedPort();
        var exits = new ConcurrentQueue<int>();
        var logs = new ConcurrentQueue<string>();
        try
        {
            var config = RnsdConfigParser.Parse($"""
                [reticulum]
                share_instance = no
                panic_on_interface_error = yes
                [interfaces]
                [[Server]]
                type = TCPServerInterface
                enabled = yes
                listen_ip = 127.0.0.1
                listen_port = {port}
                """);
            await using var host = RnsdHost.Create(config, Path.Combine(root, "transport_identity"), (_, message) => logs.Enqueue(message));
            host.ProcessTerminator = exits.Enqueue;
            await host.StartAsync(CancellationToken.None);
            var server = Assert.Single(host.Interfaces).Interface;
            for (var i = 0; i < 2; i++)
            {
                using var client = new TcpClient();
                await client.ConnectAsync(IPAddress.Loopback, port);
                await WaitUntilAsync(() => InterfaceCount(host) > 1);
                client.Client.LingerState = new LingerOption(true, 0);
            }
            await WaitUntilAsync(() => InterfaceCount(host) == 1);
            Assert.Empty(exits);
            Assert.DoesNotContain(logs, line => line.Contains("unrecoverable", StringComparison.Ordinal));
            Assert.Same(server, Assert.Single(host.Interfaces).Interface);
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    private static int InterfaceCount(RnsdHost host) => ((Array)host.GetStatistics()["interfaces"]!).Length;

    private static async Task WaitUntilAsync(Func<bool> condition)
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        while (!condition()) await Task.Delay(20, timeout.Token);
    }

    private static int ClosedPort()
    {
        using var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var port = ((IPEndPoint)listener.LocalEndpoint).Port;
        listener.Stop();
        return port;
    }

    private static string NewRoot()
    {
        var root = Path.Combine(Directory.GetCurrentDirectory(), "TestResults", "panic-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        return root;
    }

    private sealed class FailingBearer : IPacketInterface, IPacketInterfaceFailureReporting
    {
        private readonly TaskCompletionSource _closed = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public event Action<Exception, bool>? UnrecoverableFailure;
        public void Fail(bool recovering) => UnrecoverableFailure?.Invoke(new IOException("device vanished"), recovering);
        public ValueTask StartAsync(CancellationToken cancellationToken) => ValueTask.CompletedTask;
        public async IAsyncEnumerable<ReadOnlyMemory<byte>> ReceiveAsync([EnumeratorCancellation] CancellationToken cancellationToken)
        {
            await _closed.Task.WaitAsync(cancellationToken);
            yield break;
        }
        public ValueTask SendAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken) => ValueTask.CompletedTask;
        public ValueTask DisposeAsync() { _closed.TrySetResult(); return ValueTask.CompletedTask; }
    }
}
