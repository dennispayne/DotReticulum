using System.Runtime.CompilerServices;
using System.Threading.Channels;
using DotReticulum.Core;

namespace DotReticulum.Core.Tests;

[Trait("Category", "Unit")]
public class PacketInterfaceManagerTests
{
    private static readonly TimeSpan Timeout = TimeSpan.FromSeconds(10);

    private sealed class FakeInterface : IPacketInterface
    {
        private readonly Channel<ReadOnlyMemory<byte>> _incoming = Channel.CreateUnbounded<ReadOnlyMemory<byte>>();
        private int _disposed;

        public int StartCalls;
        public int DisposeCalls;
        public Exception? StartFailure;
        public Exception? SendFailure;
        public Exception? DisposeFailure;
        public int HardwareMtu { get; init; } = Packet.Mtu;
        public bool SupportsMtuDiscovery { get; init; }
        public List<byte[]> Sent { get; } = [];

        public ValueTask StartAsync(CancellationToken cancellationToken)
        {
            Interlocked.Increment(ref StartCalls);
            return StartFailure is null ? ValueTask.CompletedTask : ValueTask.FromException(StartFailure);
        }

        public async IAsyncEnumerable<ReadOnlyMemory<byte>> ReceiveAsync([EnumeratorCancellation] CancellationToken cancellationToken)
        {
            await foreach (var item in _incoming.Reader.ReadAllAsync(cancellationToken))
            {
                yield return item;
            }
        }

        public ValueTask SendAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken)
        {
            if (SendFailure is not null)
            {
                return ValueTask.FromException(SendFailure);
            }

            lock (Sent)
            {
                Sent.Add(packet.ToArray());
            }

            return ValueTask.CompletedTask;
        }

        public void Inject(byte[] data) => Assert.True(_incoming.Writer.TryWrite(data));

        public void Fault(Exception ex) => _incoming.Writer.TryComplete(ex);

        public void EndStream() => _incoming.Writer.TryComplete();

        public ValueTask DisposeAsync()
        {
            Interlocked.Increment(ref DisposeCalls);
            if (Interlocked.Exchange(ref _disposed, 1) == 0)
            {
                _incoming.Writer.TryComplete();
            }

            return DisposeFailure is null ? ValueTask.CompletedTask : ValueTask.FromException(DisposeFailure);
        }
    }

    private static Packet MakePacket(byte tag) =>
        Packet.Create(PacketType.Data, DestinationType.Plain, new byte[16], new byte[] { tag, 1, 2, 3 });

    // Pinned RNS a29bfb51c468945c96a1ee22cae0114e993e2391:
    // tests/Interop/ingress_mtu_reference.py exercises actual UDP ingress and signed announces.
    [Theory]
    [InlineData(false, false)]
    [InlineData(false, true)]
    [InlineData(true, false)]
    [InlineData(true, true)]
    public async Task IngressUsesHardwareMtuIndependentlyOfDiscoveryButAnnouncesRemainLimited(bool discovery, bool ifac)
    {
        var bearer = new FakeInterface { HardwareMtu = 1064, SupportsMtuDiscovery = discovery };
        await using var manager = new PacketInterfaceManager([bearer]);
        using var peer = ifac ? InterfaceAccessCode.Derive("mtu-test", "synthetic") : null;
        if (ifac) manager.SetInterfaceAccessCode(bearer, InterfaceAccessCode.Derive("mtu-test", "synthetic"));
        await manager.StartAsync();
        using var identity = Identity.Generate();
        var destination = Destination.Create(DestinationType.Single, "ingressmtu", ["test"], identity);
        var announce500 = Announce.Create(identity, destination, new byte[Packet.Mtu - Packet.Header1Size - Announce.MinPayloadLength]);
        var oversizedPayload = new byte[announce500.Payload.Length + 1];
        announce500.Payload.Span.CopyTo(oversizedPayload);
        const int signedPrefixLength = Identity.KeySize + Destination.NameHashLength + Announce.RandomHashLength;
        var signed = new byte[Packet.HashLength + signedPrefixLength + oversizedPayload.Length - Announce.MinPayloadLength];
        destination.Hash.CopyTo(signed, 0);
        oversizedPayload.AsSpan(0, signedPrefixLength).CopyTo(signed.AsSpan(Packet.HashLength));
        oversizedPayload.AsSpan(Announce.MinPayloadLength).CopyTo(signed.AsSpan(Packet.HashLength + signedPrefixLength));
        identity.Sign(signed).CopyTo(oversizedPayload, signedPrefixLength);
        var announce501 = Packet.Create(PacketType.Announce, DestinationType.Single, destination.Hash, oversizedPayload, mtu: 501);
        Assert.True(Announce.Validate(announce500).IsValid);
        Assert.True(Announce.Validate(announce501).IsValid);
        var packets = new[] { DataPacket(500), DataPacket(501), DataPacket(1064), announce500 };
        var oversized = DataPacket(1065);
        var sentinel = MakePacket(9);
        var frames = new List<byte[]>();
        foreach (var packet in new[] { packets[0], packets[1], oversized, packets[2], announce501, packets[3] })
        {
            var raw = packet.ToArray();
            var frame = peer is null ? raw : peer.Protect(raw);
            frames.Add(frame);
            bearer.Inject(frame);
        }
        if (peer is not null)
        {
            var invalid = peer.Protect(packets[1].ToArray());
            invalid[^1] ^= 1;
            frames.Add(invalid);
            bearer.Inject(invalid);
        }
        var lastFrame = peer is null ? sentinel.ToArray() : peer.Protect(sentinel.ToArray());
        frames.Add(lastFrame);
        bearer.Inject(lastFrame);

        await using var incoming = manager.ReceiveWithSourceAsync().GetAsyncEnumerator();
        foreach (var packet in packets.Append(sentinel))
        {
            var received = await Next(incoming);
            Assert.Same(bearer, received.Source);
            Assert.Equal(packet.ToArray(), received.Raw.ToArray());
        }

        var stats = manager.GetStatistics().Single();
        Assert.Equal(ifac ? 8 : 7, stats.ReceivedPackets);
        Assert.Equal(frames.Sum(frame => frame.Length), stats.ReceivedBytes);
        Assert.Equal(ifac ? 3 : 2, stats.MalformedPackets);
        Assert.Equal(2, stats.ProtocolViolations);
        Assert.Equal(ifac ? 1 : 0, stats.IfacViolations);
        Assert.Equal(1, stats.ReceivedAnnounces);
        Assert.Equal(500 + (peer?.Size ?? 0), stats.ReceivedAnnounceBytes);

        if (discovery)
        {
            await manager.SendToAsync(packets[1], bearer);
            Assert.Single(bearer.Sent);
        }
        else
        {
            await Assert.ThrowsAsync<ArgumentException>(async () => await manager.SendToAsync(packets[1], bearer));
            Assert.Empty(bearer.Sent);
        }
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task IngressStillEnforcesHardwareMtuBelowStandardPacketMtu(bool discovery)
    {
        var bearer = new FakeInterface { HardwareMtu = 300, SupportsMtuDiscovery = discovery };
        await using var manager = new PacketInterfaceManager([bearer]);
        await manager.StartAsync();
        bearer.Inject(DataPacket(300).ToArray());
        bearer.Inject(DataPacket(301).ToArray());
        bearer.Inject(MakePacket(1).ToArray());
        await using var incoming = manager.ReceiveWithSourceAsync().GetAsyncEnumerator();
        Assert.Equal(300, (await Next(incoming)).Raw.Length);
        Assert.Equal(1, (await Next(incoming)).Packet.Payload.Span[0]);
        var stats = manager.GetStatistics().Single();
        Assert.Equal(3, stats.ReceivedPackets);
        Assert.Equal(1, stats.MalformedPackets);
        Assert.Equal(1, stats.ProtocolViolations);
    }

    private static Packet DataPacket(int length) =>
        Packet.Create(PacketType.Data, DestinationType.Plain, new byte[16],
            Enumerable.Repeat((byte)(length % 251), length - Packet.Header1Size).ToArray(), mtu: length);

    [Fact]
    public async Task OutgoingSelectionFiltersBroadcastWithoutInventingADirectTransmitProhibition()
    {
        var receiveOnly = new FakeInterface();
        var outgoing = new FakeInterface();
        await using var manager = new PacketInterfaceManager([receiveOnly, outgoing]);
        manager.SetInterfaceOutgoing(receiveOnly, false);
        await manager.StartAsync();
        await manager.SendAsync(MakePacket(1));
        Assert.Empty(receiveOnly.Sent);
        Assert.Single(outgoing.Sent);
        var initial = manager.GetStatistics().Single(s => ReferenceEquals(s.Interface, receiveOnly));
        Assert.False(initial.Outgoing);
        Assert.Equal(0, initial.SentPackets);
        Assert.Equal(0, initial.FailedSends);

        await manager.SendToAsync(MakePacket(2), receiveOnly);
        Assert.Single(receiveOnly.Sent);
        Assert.Equal(1, manager.GetStatistics().Single(s => ReferenceEquals(s.Interface, receiveOnly)).SentPackets);
        Assert.Throws<InvalidOperationException>(() => manager.SetInterfaceOutgoing(outgoing, false));
    }

    [Fact]
    public async Task SpawnedChildrenInheritOutgoingSelectionButContinueReceiving()
    {
        var parent = new FakeSpawner();
        await using var manager = new PacketInterfaceManager([parent]);
        manager.SetInterfaceOutgoing(parent, false);
        await manager.StartAsync();
        var child = new FakeInterface();
        parent.Spawn(child);
        Assert.False(manager.IsOutgoing(child));
        await manager.SendAsync(MakePacket(1));
        Assert.Empty(child.Sent);
        await using var incoming = manager.ReceiveWithSourceAsync().GetAsyncEnumerator();
        child.Inject(MakePacket(2).ToArray());
        Assert.Same(child, (await Next(incoming)).Source);
        Assert.False(manager.GetStatistics().Single(s => ReferenceEquals(s.Interface, child)).Outgoing);
    }

    [Fact]
    public async Task AttachedInterfaceSelectionIsInstalledBeforeStart()
    {
        await using var manager = new PacketInterfaceManager([], keepAlive: true);
        await manager.StartAsync();
        var attached = new FakeInterface();
        await manager.AttachAsync(attached, outgoing: false);
        Assert.False(manager.IsOutgoing(attached));
        await manager.SendAsync(MakePacket(1));
        Assert.Empty(attached.Sent);
        await manager.SendRawToAsync(MakePacket(2).ToArray(), attached);
        Assert.Single(attached.Sent);
    }

    private sealed class IndependentChild(bool countParentTraffic) : IPacketInterface, IPacketInterfaceChildPolicy
    {
        public FakeInterface Inner { get; } = new();
        public bool InheritParentOutgoing => false;
        public bool Outgoing => true;
        public bool CountParentTraffic => countParentTraffic;
        public bool InheritParentAccessCode => false;
        public ValueTask StartAsync(CancellationToken cancellationToken) => Inner.StartAsync(cancellationToken);
        public IAsyncEnumerable<ReadOnlyMemory<byte>> ReceiveAsync(CancellationToken cancellationToken) => Inner.ReceiveAsync(cancellationToken);
        public ValueTask SendAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken) => Inner.SendAsync(packet, cancellationToken);
        public ValueTask DisposeAsync() => Inner.DisposeAsync();
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task SourceSpecificChildrenCanKeepIndependentSelectionAccessCodeAndAccounting(bool countParentTraffic)
    {
        var parent = new FakeSpawner();
        await using var manager = new PacketInterfaceManager([parent]);
        manager.SetInterfaceOutgoing(parent, false);
        manager.SetInterfaceAccessCode(parent, InterfaceAccessCode.Derive("child-policy-fixture", null, size: 8));
        await manager.StartAsync();
        var child = new IndependentChild(countParentTraffic);
        parent.Spawn(child);
        Assert.True(manager.IsOutgoing(child));
        var childStatistics = manager.GetStatistics().Single(s => ReferenceEquals(s.Interface, child));
        Assert.Null(childStatistics.IfacSize);
        Assert.Equal(8, manager.GetStatistics().Single(s => ReferenceEquals(s.Interface, parent)).IfacSize);
        await manager.SendAsync(MakePacket(1));
        var frame = Assert.Single(child.Inner.Sent);
        Assert.Equal(MakePacket(1).ToArray(), frame);
        Assert.Equal(countParentTraffic ? 1 : 0, manager.GetStatistics().Single(s => ReferenceEquals(s.Interface, parent)).SentPackets);
        await using var incoming = manager.ReceiveWithSourceAsync().GetAsyncEnumerator();
        child.Inner.Inject(MakePacket(2).ToArray());
        Assert.Same(child, (await Next(incoming)).Source);
        Assert.Equal(countParentTraffic ? 1 : 0, manager.GetStatistics().Single(s => ReferenceEquals(s.Interface, parent)).ReceivedPackets);
    }

    private sealed class FeedbackInterface : IPacketInterface, IPacketInterfaceIngressFeedback
    {
        public FakeInterface Inner { get; } = new();
        public PacketInterfaceIngressQueue? Queue { get; private set; }
        public void SetIngressQueue(PacketInterfaceIngressQueue queue) => Queue = queue;
        public ValueTask StartAsync(CancellationToken cancellationToken)
        {
            Assert.NotNull(Queue);
            return Inner.StartAsync(cancellationToken);
        }
        public IAsyncEnumerable<ReadOnlyMemory<byte>> ReceiveAsync(CancellationToken cancellationToken) => Inner.ReceiveAsync(cancellationToken);
        public ValueTask SendAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken) => Inner.SendAsync(packet, cancellationToken);
        public ValueTask DisposeAsync() => Inner.DisposeAsync();
    }

    [Fact]
    public async Task IngressFeedbackSharesActualLiveQueueWithinItsOwningManagerOnly()
    {
        var first = new FeedbackInterface();
        var second = new FeedbackInterface();
        var separate = new FeedbackInterface();
        await using var manager = new PacketInterfaceManager([first, second], channelCapacity: 2);
        await using var other = new PacketInterfaceManager([separate], channelCapacity: 4);
        Assert.Same(first.Queue, second.Queue);
        Assert.NotSame(first.Queue, separate.Queue);
        Assert.Equal(2, first.Queue!.Capacity);
        Assert.Equal(4, separate.Queue!.Capacity);
        await manager.StartAsync();
        first.Inner.Inject(MakePacket(1).ToArray());
        await WaitUntil(() => first.Queue.Depth == 1);
        Assert.Equal(0, separate.Queue.Depth);
        await using var incoming = manager.ReceiveWithSourceAsync().GetAsyncEnumerator();
        Assert.Same(first, (await Next(incoming)).Source);
        Assert.Equal(0, first.Queue.Depth);
        var attached = new FeedbackInterface();
        await manager.AttachAsync(attached);
        Assert.Same(first.Queue, attached.Queue);
    }

    private sealed class BlockingStartInterface : IPacketInterface
    {
        public TaskCompletionSource Starting { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public int Disposals;
        public async ValueTask StartAsync(CancellationToken cancellationToken)
        {
            Starting.TrySetResult();
            await Task.Delay(System.Threading.Timeout.InfiniteTimeSpan, cancellationToken);
        }
        public IAsyncEnumerable<ReadOnlyMemory<byte>> ReceiveAsync(CancellationToken cancellationToken) =>
            throw new InvalidOperationException("The cancelled interface must never receive.");
        public ValueTask SendAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken) =>
            throw new InvalidOperationException("The cancelled interface must never send.");
        public ValueTask DisposeAsync()
        {
            Interlocked.Increment(ref Disposals);
            return ValueTask.CompletedTask;
        }
    }

    private static async Task<T> Next<T>(IAsyncEnumerator<T> e)
    {
        using var cts = new CancellationTokenSource(Timeout);
        var move = e.MoveNextAsync().AsTask();
        Assert.True(await move.WaitAsync(Timeout), "stream ended unexpectedly");
        return e.Current;
    }

    private sealed class DisposalRaceInterface : IPacketInterface
    {
        private readonly TaskCompletionSource _disposed = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public TaskCompletionSource Receiving { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public ValueTask StartAsync(CancellationToken cancellationToken) => ValueTask.CompletedTask;
        public ValueTask SendAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken) => ValueTask.CompletedTask;
        public async IAsyncEnumerable<ReadOnlyMemory<byte>> ReceiveAsync([EnumeratorCancellation] CancellationToken cancellationToken)
        {
            Receiving.TrySetResult();
            await _disposed.Task;
            ObjectDisposedException.ThrowIf(_disposed.Task.IsCompleted, this);
            yield break;
        }
        public ValueTask DisposeAsync()
        {
            _disposed.TrySetResult();
            return ValueTask.CompletedTask;
        }
    }

    [Fact]
    public async Task DetachDisposalRaceDoesNotFaultOtherReceiversOrFutureAttachments()
    {
        var closing = new DisposalRaceInterface();
        var survivor = new FakeInterface();
        var diagnostics = new System.Collections.Concurrent.ConcurrentQueue<Exception>();
        await using var manager = new PacketInterfaceManager([closing, survivor], keepAlive: true);
        manager.Diagnostic += (_, error) => diagnostics.Enqueue(error);
        await manager.StartAsync();
        await closing.Receiving.Task.WaitAsync(Timeout);
        Assert.True(await manager.DetachAsync(closing).AsTask().WaitAsync(Timeout));

        var replacement = new FakeInterface();
        await manager.AttachAsync(replacement);
        await using var packets = manager.ReceiveWithSourceAsync().GetAsyncEnumerator();
        survivor.Inject(MakePacket(1).ToArray());
        Assert.Same(survivor, (await Next(packets)).Source);
        replacement.Inject(MakePacket(2).ToArray());
        Assert.Same(replacement, (await Next(packets)).Source);
        Assert.Empty(diagnostics);
    }

    [Fact]
    public async Task ReceivesParsedPacketsWithSource()
    {
        var a = new FakeInterface();
        var b = new FakeInterface();
        await using var manager = new PacketInterfaceManager([a, b]);
        await manager.StartAsync();
        await using var e = manager.ReceiveWithSourceAsync().GetAsyncEnumerator();

        a.Inject(MakePacket(1).ToArray());
        var first = await Next(e);
        Assert.Same(a, first.Source);
        Assert.Equal(1, first.Packet.Payload.Span[0]);
        Assert.Equal(MakePacket(1).ToArray(), first.Raw.ToArray());

        b.Inject(MakePacket(2).ToArray());
        var second = await Next(e);
        Assert.Same(b, second.Source);
    }

    [Fact]
    public async Task StartTwiceThrowsAndStartsEachInterfaceOnce()
    {
        var a = new FakeInterface();
        await using var manager = new PacketInterfaceManager([a]);
        await manager.StartAsync();
        await Assert.ThrowsAsync<InvalidOperationException>(async () => await manager.StartAsync());
        Assert.Equal(1, a.StartCalls);
    }

    [Fact]
    public async Task MalformedPacketsAreDroppedAndValidOnesStillFlow()
    {
        var a = new FakeInterface();
        await using var manager = new PacketInterfaceManager([a]);
        await manager.StartAsync();
        await using var e = manager.ReceiveAsync().GetAsyncEnumerator();

        a.Inject([]);
        a.Inject(new byte[10]);
        a.Inject(new byte[Packet.Mtu + 1]);
        var noPayload = new byte[Packet.Header1Size];
        a.Inject(noPayload);
        a.Inject(MakePacket(9).ToArray());

        var packet = await Next(e);
        Assert.Equal(9, packet.Payload.Span[0]);
    }

    [Fact]
    public async Task FailedStartDisposesEverythingAndRethrowsOriginal()
    {
        var a = new FakeInterface();
        var bad = new FakeInterface { StartFailure = new IOException("boom") };
        var never = new FakeInterface();
        var manager = new PacketInterfaceManager([a, bad, never]);

        var ex = await Assert.ThrowsAsync<IOException>(async () => await manager.StartAsync());
        Assert.Equal("boom", ex.Message);
        Assert.Equal(1, a.DisposeCalls);
        Assert.Equal(1, bad.DisposeCalls);
        Assert.Equal(1, never.DisposeCalls);
        Assert.Equal(0, never.StartCalls);
        await Assert.ThrowsAsync<ObjectDisposedException>(async () => await manager.StartAsync());
        await manager.DisposeAsync();
        Assert.Equal(1, a.DisposeCalls);
    }

    [Fact]
    public async Task CancelledStartDisposesInterfaces()
    {
        var a = new FakeInterface();
        var manager = new PacketInterfaceManager([a]);
        using var cts = new CancellationTokenSource();
        await cts.CancelAsync();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(async () => await manager.StartAsync(cts.Token));
        Assert.Equal(1, a.DisposeCalls);
    }

    [Fact]
    public async Task DisposeDuringReceiveEndsTheStreamAndDisposesInterfacesOnce()
    {
        var a = new FakeInterface();
        var b = new FakeInterface();
        var manager = new PacketInterfaceManager([a, b]);
        await manager.StartAsync();
        var reader = Task.Run(async () =>
        {
            await foreach (var _ in manager.ReceiveAsync())
            {
            }
        });

        await Task.Delay(50);
        await Task.WhenAll(manager.DisposeAsync().AsTask(), manager.DisposeAsync().AsTask());
        await manager.DisposeAsync();
        await reader.WaitAsync(Timeout);
        Assert.Equal(1, a.DisposeCalls);
        Assert.Equal(1, b.DisposeCalls);
        await Assert.ThrowsAsync<ObjectDisposedException>(async () => await manager.SendAsync(MakePacket(0)));
    }

    [Fact]
    public async Task DisposeAggregatesInterfaceExceptionsAndStillDisposesAll()
    {
        var a = new FakeInterface { DisposeFailure = new IOException("a") };
        var b = new FakeInterface { DisposeFailure = new InvalidOperationException("b") };
        var c = new FakeInterface();
        var manager = new PacketInterfaceManager([a, b, c]);
        await manager.StartAsync();

        var ex = await Assert.ThrowsAsync<AggregateException>(async () => await manager.DisposeAsync());
        Assert.Equal(2, ex.InnerExceptions.Count);
        Assert.Equal(1, c.DisposeCalls);

        var single = new FakeInterface { DisposeFailure = new IOException("only") };
        var m2 = new PacketInterfaceManager([single]);
        await m2.StartAsync();
        await Assert.ThrowsAsync<IOException>(async () => await m2.DisposeAsync());
    }

    [Fact]
    public async Task BackpressureBlocksReceiverWhenChannelFullWithoutLoss()
    {
        var a = new FakeInterface();
        await using var manager = new PacketInterfaceManager([a], channelCapacity: 2);
        await manager.StartAsync();

        const int Count = 20;
        for (var i = 0; i < Count; i++)
        {
            a.Inject(MakePacket((byte)i).ToArray());
        }

        await Task.Delay(200);
        await using var e = manager.ReceiveAsync().GetAsyncEnumerator();
        for (var i = 0; i < Count; i++)
        {
            var p = await Next(e);
            Assert.Equal(i, p.Payload.Span[0]);
        }
    }

    [Fact]
    public async Task DisposeWhileReceiverBlockedOnFullChannelCompletes()
    {
        var a = new FakeInterface();
        var manager = new PacketInterfaceManager([a], channelCapacity: 1);
        await manager.StartAsync();
        for (var i = 0; i < 5; i++)
        {
            a.Inject(MakePacket((byte)i).ToArray());
        }

        await Task.Delay(100);
        await manager.DisposeAsync().AsTask().WaitAsync(Timeout);
    }

    [Fact]
    public async Task SendGoesToAllAndSendExceptSkipsExcluded()
    {
        var a = new FakeInterface();
        var b = new FakeInterface();
        var c = new FakeInterface();
        await using var manager = new PacketInterfaceManager([a, b, c]);
        await manager.StartAsync();

        var p = MakePacket(5);
        await manager.SendAsync(p);
        Assert.All(new[] { a, b, c }, i => Assert.Equal(p.ToArray(), Assert.Single(i.Sent)));

        await manager.SendExceptAsync(p, b);
        Assert.Equal(2, a.Sent.Count);
        Assert.Single(b.Sent);
        Assert.Equal(2, c.Sent.Count);
    }

    [Fact]
    public async Task SendExceptValidatesArguments()
    {
        var a = new FakeInterface();
        await using var manager = new PacketInterfaceManager([a]);
        await manager.StartAsync();
        var p = MakePacket(1);

        Assert.Throws<ArgumentNullException>(() => manager.SendExceptAsync(p, null!));
        Assert.Throws<ArgumentException>(() => manager.SendExceptAsync(p, new FakeInterface()));
        await Assert.ThrowsAsync<ArgumentNullException>(async () => await manager.SendAsync(null!));
    }

    [Fact]
    public async Task SendBeforeStartThrows()
    {
        await using var manager = new PacketInterfaceManager([new FakeInterface()]);
        await Assert.ThrowsAsync<InvalidOperationException>(async () => await manager.SendAsync(MakePacket(1)));
    }

    [Fact]
    public async Task SendFailureOnOneInterfaceStillDeliversToOthers()
    {
        var a = new FakeInterface { SendFailure = new IOException("down") };
        var b = new FakeInterface();
        await using var manager = new PacketInterfaceManager([a, b]);
        await manager.StartAsync();

        var ex = await Assert.ThrowsAsync<IOException>(async () => await manager.SendAsync(MakePacket(1)));
        Assert.Equal("down", ex.Message);
        Assert.Single(b.Sent);

        a.SendFailure = new IOException("x");
        b.SendFailure = new IOException("y");
        await Assert.ThrowsAsync<AggregateException>(async () => await manager.SendAsync(MakePacket(1)));
    }

    [Fact]
    public async Task ReceiverFaultCompletesChannelWithThatException()
    {
        var a = new FakeInterface();
        var b = new FakeInterface();
        await using var manager = new PacketInterfaceManager([a, b]);
        await manager.StartAsync();
        await using var e = manager.ReceiveAsync().GetAsyncEnumerator();

        a.Inject(MakePacket(1).ToArray());
        Assert.Equal(1, (await Next(e)).Payload.Span[0]);

        a.Fault(new IOException("link lost"));
        var ex = await Assert.ThrowsAsync<IOException>(async () => await e.MoveNextAsync().AsTask().WaitAsync(Timeout));
        Assert.Equal("link lost", ex.Message);
    }

    [Fact]
    public async Task CleanEndOfOneInterfaceDoesNotEndOthersButAllEndedCompletesChannel()
    {
        var a = new FakeInterface();
        var b = new FakeInterface();
        await using var manager = new PacketInterfaceManager([a, b]);
        await manager.StartAsync();
        await using var e = manager.ReceiveAsync().GetAsyncEnumerator();

        a.EndStream();
        await Task.Delay(50);
        b.Inject(MakePacket(3).ToArray());
        Assert.Equal(3, (await Next(e)).Payload.Span[0]);

        b.EndStream();
        Assert.False(await e.MoveNextAsync().AsTask().WaitAsync(Timeout));
    }

    [Fact]
    public async Task ReceiveHonoursConsumerCancellation()
    {
        var a = new FakeInterface();
        await using var manager = new PacketInterfaceManager([a]);
        await manager.StartAsync();
        using var cts = new CancellationTokenSource(100);
        await Assert.ThrowsAnyAsync<OperationCanceledException>(async () =>
        {
            await foreach (var _ in manager.ReceiveAsync(cts.Token))
            {
            }
        });
    }

    [Fact]
    public void ConstructorValidatesArguments()
    {
        var a = new FakeInterface();
        Assert.Throws<ArgumentNullException>(() => new PacketInterfaceManager(null!));
        Assert.Throws<ArgumentOutOfRangeException>(() => new PacketInterfaceManager([a], 0));
        Assert.Throws<ArgumentException>(() => new PacketInterfaceManager([a, a]));
    }

    private sealed class FakeSpawner : ISpawningPacketInterface
    {
        private readonly Channel<ReadOnlyMemory<byte>> _never = Channel.CreateUnbounded<ReadOnlyMemory<byte>>();
        public event Action<IPacketInterface>? ChildConnected;
        public void Spawn(IPacketInterface child) => ChildConnected?.Invoke(child);
        public ValueTask StartAsync(CancellationToken cancellationToken) => ValueTask.CompletedTask;
        public IAsyncEnumerable<ReadOnlyMemory<byte>> ReceiveAsync(CancellationToken cancellationToken) => _never.Reader.ReadAllAsync(cancellationToken);
        public ValueTask SendAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken) => ValueTask.CompletedTask;

        public ValueTask DisposeAsync()
        {
            _never.Writer.TryComplete();
            return ValueTask.CompletedTask;
        }
    }

    [Fact]
    public async Task SpawnedChildrenAreAdoptedReceivedFromAndRemovedWhenTheirStreamEnds()
    {
        var spawner = new FakeSpawner();
        await using var manager = new PacketInterfaceManager([spawner]);
        await manager.StartAsync();
        await using var e = manager.ReceiveWithSourceAsync().GetAsyncEnumerator();

        var child1 = new FakeInterface();
        var child2 = new FakeInterface();
        spawner.Spawn(child1);
        spawner.Spawn(child2);
        Assert.True(manager.Contains(child1));
        Assert.Equal(3, manager.Interfaces.Count);

        child2.Inject(MakePacket(9).ToArray());
        Assert.Same(child2, (await Next(e)).Source);

        // A broadcast reaches every child; a unicast and SendExcept reach exactly the intended ones.
        await manager.SendAsync(MakePacket(1));
        await manager.SendExceptAsync(MakePacket(2), child1);
        await manager.SendToAsync(MakePacket(3), child1);
        Assert.Equal([1, 3], child1.Sent.Select(p => Packet.Parse(p).Payload.Span[0]).Select(b => (int)b));
        Assert.Equal([1, 2], child2.Sent.Select(p => Packet.Parse(p).Payload.Span[0]).Select(b => (int)b));

        child1.EndStream();
        await WaitUntil(() => !manager.Contains(child1) && Volatile.Read(ref child1.DisposeCalls) > 0);
        Assert.Equal(1, child1.DisposeCalls);
        await Assert.ThrowsAsync<ArgumentException>(async () => await manager.SendToAsync(MakePacket(4), child1));
        Assert.True(manager.Contains(child2));
    }

    [Fact]
    public async Task FaultingChildIsRemovedWithoutFaultingTheManager()
    {
        var spawner = new FakeSpawner();
        await using var manager = new PacketInterfaceManager([spawner]);
        await manager.StartAsync();
        await using var e = manager.ReceiveWithSourceAsync().GetAsyncEnumerator();

        var bad = new FakeInterface();
        var good = new FakeInterface();
        spawner.Spawn(bad);
        spawner.Spawn(good);
        bad.Fault(new IOException("connection reset"));
        await WaitUntil(() => !manager.Contains(bad));

        good.Inject(MakePacket(5).ToArray());
        Assert.Same(good, (await Next(e)).Source);
    }

    [Fact]
    public async Task ChildSpawnedAfterDisposalIsDisposedNotAdopted()
    {
        var spawner = new FakeSpawner();
        var manager = new PacketInterfaceManager([spawner]);
        await manager.StartAsync();
        await manager.DisposeAsync();

        var late = new FakeInterface();
        spawner.Spawn(late); // the manager already unsubscribed, so nothing adopts it
        Assert.False(manager.Contains(late));
    }

    [Fact]
    public async Task SendToRequiresStartedManagerAndKnownInterface()
    {
        var a = new FakeInterface();
        await using var manager = new PacketInterfaceManager([a]);
        await Assert.ThrowsAsync<InvalidOperationException>(async () => await manager.SendToAsync(MakePacket(1), a));
        await manager.StartAsync();
        await Assert.ThrowsAsync<ArgumentException>(async () => await manager.SendToAsync(MakePacket(1), new FakeInterface()));
        await manager.SendToAsync(MakePacket(1), a);
        Assert.Single(a.Sent);
    }

    [Fact]
    public async Task RuntimeAttachDetachKeepsOtherTrafficAndSupportsEmptyHost()
    {
        await using var manager = new PacketInterfaceManager([], keepAlive: true);
        await manager.StartAsync();
        await using var received = manager.ReceiveWithSourceAsync().GetAsyncEnumerator();
        var a = new FakeInterface();
        var b = new FakeInterface();
        await manager.AttachAsync(a);
        await manager.AttachAsync(b);
        Assert.Equal(1, a.StartCalls);
        Assert.True(await manager.DetachAsync(a));
        Assert.False(await manager.DetachAsync(a));
        Assert.Equal(1, a.DisposeCalls);
        b.Inject(MakePacket(1).ToArray());
        Assert.Same(b, (await Next(received)).Source);
        await manager.DetachAsync(b);
        var c = new FakeInterface();
        await manager.AttachAsync(c);
        c.Inject(MakePacket(2).ToArray());
        Assert.Same(c, (await Next(received)).Source);
    }

    [Fact]
    public async Task FailedRuntimeAttachCleansOnlyNewInterface()
    {
        var good = new FakeInterface();
        await using var manager = new PacketInterfaceManager([good], keepAlive: true);
        await manager.StartAsync();
        var bad = new FakeInterface { StartFailure = new IOException("bind failed") };
        await Assert.ThrowsAsync<IOException>(async () => await manager.AttachAsync(bad));
        Assert.Equal(1, bad.DisposeCalls);
        Assert.False(manager.Contains(bad));
        Assert.True(manager.Contains(good));
        await manager.SendAsync(MakePacket(3));
        Assert.Single(good.Sent);
        await Assert.ThrowsAsync<ArgumentException>(async () => await manager.AttachAsync(good));
        Assert.Equal(0, good.DisposeCalls);
    }

    [Fact]
    public async Task DisposalCancelsAnInFlightAttachmentAndJoinsItsCleanup()
    {
        var manager = new PacketInterfaceManager([], keepAlive: true);
        await manager.StartAsync();
        var iface = new BlockingStartInterface();
        var attachment = manager.AttachAsync(iface).AsTask();
        await iface.Starting.Task.WaitAsync(Timeout);
        await manager.DisposeAsync().AsTask().WaitAsync(Timeout);
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => attachment);
        Assert.Equal(1, iface.Disposals);
        Assert.Empty(manager.Interfaces);
    }

    [Fact]
    public async Task DetachParentCancelsBlockedChildAndDisposesAllPeers()
    {
        var spawner = new FakeSpawner();
        await using var manager = new PacketInterfaceManager([spawner], channelCapacity: 1, keepAlive: true);
        await manager.StartAsync();
        var child = new FakeInterface();
        spawner.Spawn(child);
        for (var i = 0; i < 4; i++) child.Inject(MakePacket((byte)i).ToArray());
        await WaitUntil(() => manager.GetStatistics().Single(s => ReferenceEquals(s.Interface, child)).BackpressureWaits > 0);
        await manager.DetachAsync(spawner).AsTask().WaitAsync(Timeout);
        Assert.Empty(manager.Interfaces);
        Assert.Equal(1, child.DisposeCalls);
        var replacement = new FakeInterface();
        await manager.AttachAsync(replacement);
        replacement.Inject(MakePacket(9).ToArray());
        await using var reader = manager.ReceiveWithSourceAsync().GetAsyncEnumerator();
        Assert.Same(replacement, (await Next(reader)).Source);
    }

    [Fact]
    public async Task StatisticsMeasurePacketsFailuresPressureAndPersistParentTotalsAfterPeerCloses()
    {
        var spawner = new FakeSpawner();
        await using var manager = new PacketInterfaceManager([spawner], channelCapacity: 1, keepAlive: true);
        await manager.StartAsync();
        var child = new FakeInterface();
        spawner.Spawn(child);
        var packet = MakePacket(1);
        var announce = Packet.Create(PacketType.Announce, DestinationType.Single, new byte[16], new byte[] { 4 });
        child.Inject([0]);
        child.Inject(announce.ToArray());
        child.Inject(packet.ToArray());
        await WaitUntil(() => manager.GetStatistics().Single(s => ReferenceEquals(s.Interface, child)).BackpressureWaits == 1);
        Assert.Equal(1, manager.QueuedPackets);
        Assert.Equal(1, manager.QueuePressure);
        await using var reader = manager.ReceiveAsync().GetAsyncEnumerator();
        Assert.Equal(PacketType.Announce, (await Next(reader)).PacketType);
        await Next(reader);
        await manager.SendAsync(announce);
        child.SendFailure = new IOException("peer failed");
        var diagnostics = new List<Exception>();
        manager.Diagnostic += (_, error) => diagnostics.Add(error);
        await Assert.ThrowsAsync<IOException>(async () => await manager.SendToAsync(packet, child));
        var stats = manager.GetStatistics().Single(s => ReferenceEquals(s.Interface, child));
        Assert.Equal(1 + announce.ToArray().Length + packet.ToArray().Length, stats.ReceivedBytes);
        Assert.Equal(3, stats.ReceivedPackets);
        Assert.Equal(1, stats.MalformedPackets);
        Assert.Equal(announce.ToArray().Length, stats.ReceivedAnnounceBytes);
        Assert.Equal(announce.ToArray().Length, stats.SentBytes);
        Assert.Equal(1, stats.SentAnnounces);
        Assert.Equal(1, stats.FailedSends);
        Assert.Equal(packet.ToArray().Length, stats.FailedSendBytes);
        Assert.Single(diagnostics);
        child.EndStream();
        await WaitUntil(() => !manager.Contains(child));
        var parent = Assert.Single(manager.GetStatistics());
        Assert.Equal(stats.ReceivedBytes, parent.ReceivedBytes);
        Assert.Equal(stats.SentBytes, parent.SentBytes);
        Assert.Equal(stats.FailedSends, parent.FailedSends);
    }

    [Fact]
    public async Task ChildFailureDiagnosticsCannotBreakUnrelatedProcessing()
    {
        var spawner = new FakeSpawner();
        await using var manager = new PacketInterfaceManager([spawner]);
        await manager.StartAsync();
        manager.Diagnostic += (_, _) => throw new InvalidOperationException("observer");
        var good = new FakeInterface();
        var bad = new FakeInterface();
        spawner.Spawn(good);
        spawner.Spawn(bad);
        bad.Fault(new IOException("reset"));
        await WaitUntil(() => !manager.Contains(bad));
        good.Inject(MakePacket(5).ToArray());
        await using var reader = manager.ReceiveAsync().GetAsyncEnumerator();
        Assert.Equal(5, (await Next(reader)).Payload.Span[0]);
    }

    private static async Task WaitUntil(Func<bool> condition)
    {
        var deadline = DateTime.UtcNow + Timeout;
        while (!condition())
        {
            Assert.True(DateTime.UtcNow < deadline, "condition not reached in time");
            await Task.Delay(10);
        }
    }
}
