using System.Collections.Concurrent;
using System.Text.Json;
using System.Threading.Channels;
using DotReticulum.Core;

namespace DotReticulum.Transport.Tests;

// Executed RNS 1.5.7 a29bfb51c468945c96a1ee22cae0114e993e2391 ingress vectors:
// GeneratePathRequestIngressVectors.py. This is not live-node interoperability.
[Trait("Category", "Unit")]
public sealed class PathRequestIngressTests
{
    private static readonly JsonElement Vectors = JsonDocument.Parse(File.ReadAllText(
        Path.Combine(AppContext.BaseDirectory, "Fixtures", "PathRequestIngress-vectors.json"))).RootElement;

    public static IEnumerable<object[]> Cases() => Vectors.GetProperty("cases").EnumerateArray()
        .Select(item => new object[] { item.GetProperty("length").GetInt32() });

    [Theory]
    [MemberData(nameof(Cases))]
    public async Task ReceiveLoopAccountsAndForwardsLikeReference(int length)
    {
        var expected = Vectors.GetProperty("cases").EnumerateArray()
            .Single(item => item.GetProperty("length").GetInt32() == length);
        var ingress = new Bearer();
        var egress = new Bearer();
        await using var manager = new PacketInterfaceManager([ingress, egress]);
        await using var router = new TransportRouter(manager, new TransportRouterOptions { TransportEnabled = true });
        router.SetInterfaceMode(ingress, InterfaceMode.Gateway);
        using var identity = Identity.Generate();
        var destination = Destination.Create(DestinationType.Single, "path-ingress", ["sentinel"], identity);
        router.RegisterLocalDestination(new LocalDestination(identity, destination));
        await manager.StartAsync();
        using var stop = new CancellationTokenSource();
        var run = router.RunAsync(stop.Token);
        try
        {
            var payload = Enumerable.Range(0, length).Select(i => (byte)i).ToArray();
            var request = Packet.Create(PacketType.Data, DestinationType.Plain, TransportRouter.PathRequestHash, payload);
            await ingress.Inject(request);
            await SendSentinel(ingress, destination.Hash, 0xA1);
            await LinkTests.Until(() => ingress.Sent.Count == 1);
            Assert.Equal(expected.GetProperty("violations").GetInt64(), Statistics(manager, ingress).ProtocolViolations);
            var forwards = egress.Sent.Select(raw => Packet.Parse(raw)).ToArray();
            Assert.Equal(expected.GetProperty("queued").GetBoolean() ? 1 : 0, forwards.Length);
            if (forwards.Length != 0)
            {
                var uniqueTag = Convert.FromHexString(expected.GetProperty("uniqueTags")[0].GetString()!);
                var forwarded = forwards[0].Payload.ToArray();
                Assert.Equal(uniqueTag[..16], forwarded[..16]);
                Assert.Equal(uniqueTag[16..], forwarded[32..]);
            }

            if (length == 49)
            {
                await ingress.Inject(request);
                await SendSentinel(ingress, destination.Hash, 0xA2);
                await LinkTests.Until(() => ingress.Sent.Count == 2);
                Assert.Equal(expected.GetProperty("violationsAfterDuplicate").GetInt64(), Statistics(manager, ingress).ProtocolViolations);
                Assert.Single(egress.Sent);
            }
        }
        finally
        {
            await stop.CancelAsync();
            await run;
        }
    }

    private static PacketInterfaceStatistics Statistics(PacketInterfaceManager manager, IPacketInterface source) =>
        manager.GetStatistics().Single(item => ReferenceEquals(item.Interface, source));

    private static ValueTask SendSentinel(Bearer ingress, byte[] destination, byte tag) =>
        ingress.Inject(Packet.Create(PacketType.Data, DestinationType.Plain, TransportRouter.PathRequestHash,
            (byte[])[.. destination, .. Enumerable.Repeat(tag, 16)]));

    private sealed class Bearer : IPacketInterface
    {
        private readonly Channel<ReadOnlyMemory<byte>> _inbound = System.Threading.Channels.Channel.CreateBounded<ReadOnlyMemory<byte>>(16);
        public ConcurrentQueue<byte[]> Sent { get; } = new();
        public ValueTask StartAsync(CancellationToken cancellationToken) => ValueTask.CompletedTask;
        public IAsyncEnumerable<ReadOnlyMemory<byte>> ReceiveAsync(CancellationToken cancellationToken) =>
            _inbound.Reader.ReadAllAsync(cancellationToken);
        public ValueTask Inject(Packet packet) => _inbound.Writer.WriteAsync(packet.ToArray());
        public ValueTask SendAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken)
        {
            cancellationToken.ThrowIfCancellationRequested();
            Sent.Enqueue(packet.ToArray());
            return ValueTask.CompletedTask;
        }
        public ValueTask DisposeAsync()
        {
            _inbound.Writer.TryComplete();
            return ValueTask.CompletedTask;
        }
    }
}
