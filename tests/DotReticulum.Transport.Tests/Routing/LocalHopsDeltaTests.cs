using System.Runtime.CompilerServices;
using System.Text.Json;
using DotReticulum.Core;

namespace DotReticulum.Transport.Tests;

// GenerateHopsDeltaVectors.py executes unmodified Transport._outbound/should_apply_delta/mangle_hops
// (Transport.py:1396-1437, 1589-1616) at a29bfb51c468945c96a1ee22cae0114e993e2391 and records the Transport.py SHA-256.
// Forwarding cases follow Transport.py:2037-2052 and 2111 (local-client branches).
[Trait("Category", "Unit")]
public sealed class LocalHopsDeltaTests
{
    private const byte Delta = 5;

    private static readonly JsonElement Vectors = JsonDocument.Parse(File.ReadAllText(
        Path.Combine(AppContext.BaseDirectory, "Fixtures", "hops-delta-vectors.json"))).RootElement;

    private static byte[] Hex(JsonElement element, string key) => Convert.FromHexString(element.GetProperty(key).GetString()!);

    public static IEnumerable<object[]> OutboundCases() => Vectors.GetProperty("cases").EnumerateArray()
        // Upstream's is_shared_instance exclusion is the shared-instance listener; natively that listener is never a send target.
        .Where(item => item.GetProperty("interfaceKind").GetString() != "shared-instance")
        .Select(item => new object[] { item.GetProperty("name").GetString()! });

    [Theory]
    [MemberData(nameof(OutboundCases))]
    public async Task LocallyOriginatedTrafficMatchesActualReferenceOutbound(string name)
    {
        var vector = Vectors.GetProperty("cases").EnumerateArray().Single(item => item.GetProperty("name").GetString() == name);
        var bearer = new RecordingInterface();
        await using var manager = new PacketInterfaceManager([bearer]);
        await manager.StartAsync();
        using var transportIdentity = Identity.FromPrivateKey(Hex(Vectors, "transportPrivateKey"));
        await using var router = new TransportRouter(manager, new TransportRouterOptions
        {
            TransportIdentity = transportIdentity,
            LocalHopsDelta = (byte)vector.GetProperty("delta").GetInt32(),
        });
        Assert.Equal(Hex(Vectors, "transportHash"), router.TransportId);

        if (vector.GetProperty("pathHops").ValueKind == JsonValueKind.Number)
            await SeedPathAsync(router, bearer, vector.GetProperty("pathHops").GetInt32());
        if (vector.GetProperty("interfaceKind").GetString() == "local-client") router.RegisterLocalClientInterface(bearer);
        if (vector.GetProperty("sharedClient").GetBoolean()) router.ConfigureSharedClient(true);
        bearer.Sent.Clear();

        var packet = Packet.Parse(Hex(vector, "input"));
        Assert.Equal(vector.GetProperty("shouldApplyDelta").GetBoolean(), router.ShouldApplyHopsDelta(packet, bearer));
        if (packet.DestinationType == DestinationType.Link) await router.SendLocalToAsync(packet, bearer, CancellationToken.None);
        else await router.SendAsync(packet);

        var expected = vector.GetProperty("transmitted").EnumerateArray().Select(item => Convert.FromHexString(item.GetString()!)).ToArray();
        Assert.Equal(expected, bearer.Sent);
    }

    [Fact]
    public async Task LocalClientTrafficLeavingTheInstanceCarriesTheDeltaButReturnTrafficDoesNot()
    {
        var withDelta = await ForwardFromLocalClientAsync(Delta);
        var without = await ForwardFromLocalClientAsync(0);
        Assert.Equal(0x50, withDelta[0] & 0xF0);
        Assert.Equal(Delta, withDelta[1]);
        Assert.Equal(0, without[1]);
        Assert.Equal(without[2..], withDelta[2..]);
        Assert.Equal(Hex(Vectors, "nextHop"), withDelta[2..18]);
    }

    [Theory]
    [InlineData(Delta, true)]
    [InlineData(0, false)]
    public async Task TransportedPacketForALocalClientIsStrippedToHeader1OnlyWithTheDelta(byte delta, bool stripped)
    {
        var (router, manager, remote, client) = await CreateSharedInstanceAsync(delta);
        await using var _ = manager;
        await using var __ = router;
        using var identity = Identity.Generate();
        var destination = Destination.Create(DestinationType.Single, "dotreticulum", ["hopsdelta", "local"], identity);
        await router.HandleAsync(Received(Announce.Create(identity, destination), client));
        Assert.Equal(0, router.HopsTo(destination.Hash));
        client.Sent.Clear();

        var transported = Packet.Create(PacketType.Data, DestinationType.Single, destination.Hash, "to-local-client"u8.ToArray(),
            headerType: HeaderType.Header2, transportId: router.TransportId, transportType: TransportType.Transport, contextFlag: true);
        await router.HandleAsync(Received(transported, remote));

        var sent = Assert.Single(client.Sent);
        var raw = transported.ToArray();
        if (stripped)
            Assert.Equal([(byte)(raw[0] & 0x0F), 1, .. raw[18..]], sent);
        else
            Assert.Equal([raw[0], 1, .. raw[2..]], sent);
    }

    [Fact]
    public void GeneratedDeltaCoversExactlyTheUpstreamRange()
    {
        var seen = new HashSet<byte>();
        for (var i = 0; i < 6000; i++) seen.Add(TransportRouter.GenerateLocalHopsDelta());
        Assert.Equal(Enumerable.Range(2, 6).Select(value => (byte)value), seen.Order());
    }

    [Fact]
    public async Task DeltaAtOrAboveTheHopLimitIsRejected()
    {
        await using var manager = new PacketInterfaceManager([new RecordingInterface()]);
        Assert.Throws<ArgumentOutOfRangeException>(() => new TransportRouter(manager, new TransportRouterOptions { LocalHopsDelta = Packet.HopLimit }));
    }

    private static async Task<byte[]> ForwardFromLocalClientAsync(byte delta)
    {
        var (router, manager, remote, client) = await CreateSharedInstanceAsync(delta);
        await using var _ = manager;
        await using var __ = router;
        var destinationHash = await SeedPathAsync(router, remote, 3);
        remote.Sent.Clear();
        var packet = Packet.Create(PacketType.Data, DestinationType.Single, destinationHash, "from-local-client"u8.ToArray());
        await router.HandleAsync(Received(packet, client));
        return Assert.Single(remote.Sent);
    }

    private static async Task<(TransportRouter Router, PacketInterfaceManager Manager, RecordingInterface Remote, RecordingInterface Client)>
        CreateSharedInstanceAsync(byte delta)
    {
        var remote = new RecordingInterface();
        var client = new RecordingInterface();
        var manager = new PacketInterfaceManager([remote, client]);
        await manager.StartAsync();
        var router = new TransportRouter(manager, new TransportRouterOptions
        {
            TransportEnabled = true,
            TransportIdentity = Identity.FromPrivateKey(Hex(Vectors, "transportPrivateKey")),
            LocalHopsDelta = delta,
        });
        router.RegisterLocalClientInterface(client);
        return (router, manager, remote, client);
    }

    /// <summary>Learns the vector destination at <paramref name="pathHops"/> hops; beyond one hop the next hop is the vector's.</summary>
    private static async Task<byte[]> SeedPathAsync(TransportRouter router, IPacketInterface bearer, int pathHops)
    {
        using var identity = Identity.FromPrivateKey(Hex(Vectors, "destinationPrivateKey"));
        var destination = Destination.Create(DestinationType.Single, "dotreticulum", ["hopsdelta"], identity);
        Assert.Equal(Hex(Vectors, "destinationHash"), destination.Hash);
        var announce = Announce.Create(identity, destination);
        if (pathHops > 1)
            announce = Packet.Create(PacketType.Announce, DestinationType.Single, destination.Hash, announce.Payload, announce.Context,
                HeaderType.Header2, Hex(Vectors, "nextHop"), TransportType.Transport, announce.ContextFlag, (byte)(pathHops - 1));
        await router.HandleAsync(Received(announce, bearer));
        Assert.Equal(pathHops, router.HopsTo(destination.Hash));
        return destination.Hash;
    }

    private static ReceivedPacket Received(Packet packet, IPacketInterface source) => new(packet.ToArray(), packet, source);

    private sealed class RecordingInterface : IPacketInterface
    {
        public List<byte[]> Sent { get; } = [];
        public ValueTask StartAsync(CancellationToken cancellationToken) => ValueTask.CompletedTask;
        public ValueTask SendAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken)
        {
            lock (Sent) Sent.Add(packet.ToArray());
            return ValueTask.CompletedTask;
        }
        public async IAsyncEnumerable<ReadOnlyMemory<byte>> ReceiveAsync([EnumeratorCancellation] CancellationToken cancellationToken)
        {
            await Task.Delay(Timeout.InfiniteTimeSpan, cancellationToken);
            yield break;
        }
        public ValueTask DisposeAsync() => ValueTask.CompletedTask;
    }
}
