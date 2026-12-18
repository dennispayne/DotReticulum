using System.Threading.Channels;
using DotReticulum.Core;

namespace DotReticulum.Transport;

/// <summary>
/// Owns every link of a <see cref="TransportRouter"/>: pending/active registries, the outbound packet queue, an ordered callback dispatcher and the
/// watchdog tick. Background loops start lazily with the first link and stop with <see cref="StopAsync"/> (the router's run loop does this on exit).
/// </summary>
public sealed class LinkManager : IAsyncDisposable
{
    public const int WorkQueueCapacity = 256;
    public const int ObserverConcurrency = 4;
    public const int RequestConcurrency = 4;
    public const int MaximumLinks = 1024;
    private static readonly TimeSpan TickInterval = TimeSpan.FromMilliseconds(100);

    private readonly TransportRouter _router;
    private readonly PacketInterfaceManager _manager;
    private readonly TimeProvider _time;
    private readonly object _gate = new();
    private readonly Dictionary<string, Link> _pending = [];
    private readonly Dictionary<string, Link> _active = [];
    private readonly Channel<(Packet Packet, IPacketInterface? Interface, TaskCompletionSource? Sent, PacketReceipt? Receipt)> _outbound =
        System.Threading.Channels.Channel.CreateBounded<(Packet, IPacketInterface?, TaskCompletionSource?, PacketReceipt?)>(WorkQueueCapacity);
    private sealed record ObserverWork(Func<ValueTask> Invoke, Action? Rejected);
    private readonly Channel<ObserverWork> _callbacks = System.Threading.Channels.Channel.CreateBounded<ObserverWork>(WorkQueueCapacity);
    private readonly Channel<Func<ValueTask>> _requests = System.Threading.Channels.Channel.CreateBounded<Func<ValueTask>>(WorkQueueCapacity);
    private readonly SemaphoreSlim _observerSlots = new(ObserverConcurrency, ObserverConcurrency);
    private readonly SemaphoreSlim _requestSlots = new(RequestConcurrency, RequestConcurrency);
    private readonly HashSet<Task> _invocations = [];
    private readonly HashSet<Task> _requiredCleanup = [];
    private ResourcePolicy _defaultResourcePolicy = new();

    /// <summary>Defaults for newly created links; existing links keep their policy.</summary>
    public ResourcePolicy DefaultResourcePolicy
    {
        get => Volatile.Read(ref _defaultResourcePolicy);
        set
        {
            ArgumentNullException.ThrowIfNull(value);
            value.Validate();
            Volatile.Write(ref _defaultResourcePolicy, value);
        }
    }
    private CancellationTokenSource? _cts;
    private Task[] _loops = [];
    private bool _stopping;
    private bool _disposed;
    private bool _suspended;
    private Task? _stopTask;

    internal LinkManager(TransportRouter router, PacketInterfaceManager manager, TimeProvider time)
    {
        _router = router;
        _manager = manager;
        _time = time;
    }

    /// <summary>Monotonic seconds.</summary>
    public double Now => _time.GetTimestamp() / (double)_time.TimestampFrequency;

    public double UnixNow => _time.GetUtcNow().ToUnixTimeMilliseconds() / 1000.0;

    public Action<string>? Log => _router.Log;

    public TransportRouter Router => _router;
    public int QueuedOutboundPackets => _outbound.Reader.Count;
    public int QueuedCallbacks => _callbacks.Reader.Count;
    public int QueuedRequests => _requests.Reader.Count;
    public int ExecutingApplicationWork { get { lock (_gate) return _invocations.Count; } }

    public IReadOnlyList<Link> Links
    {
        get
        {
            lock (_gate) return [.. _pending.Values, .. _active.Values];
        }
    }

    /// <summary>Initiates a link to a destination whose identity is known. The request goes out along the router's path for <paramref name="destinationHash"/>.</summary>
    public Link Connect(Identity destinationIdentity, byte[] destinationHash, Action<Link>? established = null, Action<Link>? closed = null,
        double? establishmentTimeout = null)
    {
        ArgumentNullException.ThrowIfNull(destinationIdentity);
        ArgumentNullException.ThrowIfNull(destinationHash);
        if (destinationHash.Length != Destination.HashLength) throw new ArgumentException("Destination hash must contain 16 bytes.", nameof(destinationHash));
        var hops = _router.HopsTo(destinationHash) ?? Packet.HopLimit;
        var timeout = establishmentTimeout ?? ((Link.EstablishmentTimeoutPerHop * Math.Max(1, hops)) + _router.FirstHopTimeout(destinationHash));
        if (!double.IsFinite(timeout) || timeout <= 0) throw new ArgumentOutOfRangeException(nameof(establishmentTimeout));
        lock (_gate)
        {
            if (_router.IsIdentityBlocked(destinationIdentity.Hash)) throw new InvalidOperationException("The destination identity is blocked.");
            if (_active.Count + _pending.Count >= MaximumLinks) throw new InvalidOperationException("The link manager's link limit has been reached.");
            EnsureStarted();
            _suspended = false;
            var link = Link.CreateInitiator(this, destinationIdentity, destinationHash, hops, timeout);
            link.Established = established;
            link.Closed = closed;
            link.RequestTime = Now;
            _pending[link.LinkIdHex] = link;
            if (!_outbound.Writer.TryWrite((link.RequestPacket!, null, null, null)))
            {
                Report("Link outbound queue is full; link establishment rejected.");
                link.FailEstablishment();
            }
            else link.HadOutbound();
            return link;
        }
    }

    public Link? Find(ReadOnlySpan<byte> linkId)
    {
        var key = Convert.ToHexStringLower(linkId);
        lock (_gate) return _active.GetValueOrDefault(key) ?? _pending.GetValueOrDefault(key);
    }

    internal bool Enqueue(Packet packet, IPacketInterface? iface, TaskCompletionSource? sent = null, PacketReceipt? receipt = null)
    {
        lock (_gate)
        {
            if (_stopping || _disposed || _suspended)
            {
                Report("Link packet rejected because the link manager is stopped.");
                sent?.TrySetException(new IOException("The link manager is stopped."));
                return false;
            }
            EnsureStarted();
            if (_outbound.Writer.TryWrite((packet, iface, sent, receipt))) return true;
            Report("Link outbound queue is full; packet rejected.");
            sent?.TrySetException(new IOException("The link outbound queue is full."));
            return false;
        }
    }

    internal void Dispatch(Action action) => DispatchAsync(() => { action(); return ValueTask.CompletedTask; });

    internal void DispatchAsync(Func<ValueTask> action, Action? rejected = null)
    {
        var work = new ObserverWork(action, rejected);
        lock (_gate)
        {
            if (_stopping)
            {
                if (_callbacks.Writer.TryWrite(work)) return;
            }
            else if (!_disposed && !_suspended)
            {
                EnsureStarted();
                if (_callbacks.Writer.TryWrite(work)) return;
            }
            else
            {
                if (StartInvocation(action, _observerSlots, out _)) return;
            }
        }
        rejected?.Invoke();
        Report("Link observer queue or concurrency exhausted; notification rejected.");
    }

    internal bool DispatchRequest(Action action) => DispatchRequestAsync(_ => { action(); return ValueTask.CompletedTask; });

    internal bool DispatchRequestAsync(Func<CancellationToken, ValueTask> action)
    {
        lock (_gate)
        {
            if (_stopping || _disposed || _suspended)
            {
                Report("Link request work rejected because the manager is stopped.");
                return false;
            }
            EnsureStarted();
            var cancellation = _cts!.Token;
            if (_requests.Writer.TryWrite(() => action(cancellation))) return true;
            Report("Link request queue is full; request rejected.");
            return false;
        }
    }

    internal void Activate(Link link)
    {
        lock (_gate)
        {
            if (_stopping || _disposed) return;
            _pending.Remove(link.LinkIdHex);
            _active[link.LinkIdHex] = link;
        }
    }

    internal void Remove(Link link)
    {
        lock (_gate)
        {
            _pending.Remove(link.LinkIdHex);
            _active.Remove(link.LinkIdHex);
        }
    }

    /// <summary>LINKREQUEST addressed to a local destination (upstream <c>Destination.incoming_link_request</c>).</summary>
    internal async ValueTask HandleLinkRequestAsync(ReceivedPacket received, LocalDestination destination, CancellationToken cancellationToken)
    {
        if (!destination.AcceptLinks)
        {
            return;
        }

        await ResolvePhysicalLayerAsync(null, received.Packet, cancellationToken).ConfigureAwait(false);
        Link? link;
        lock (_gate)
        {
            if (_stopping || _disposed) return;
            var key = Convert.ToHexStringLower(Link.LinkIdFromRequest(received.Packet));
            if (_active.ContainsKey(key) || _pending.ContainsKey(key)) return;
            if (_active.Count + _pending.Count >= MaximumLinks)
            {
                Report("Incoming link rejected because the link limit has been reached.");
                return;
            }
            EnsureStarted();
            _suspended = false;
            link = Link.ValidateRequest(this, destination, received);
            if (link is null) return;
            _active[link.LinkIdHex] = link;
        }
        Log?.Invoke($"Incoming link request {link.LinkIdHex} accepted");
    }

    /// <summary>LRPROOF for a link we initiated. Returns true when it belonged to a pending local link.</summary>
    internal async ValueTask<bool> HandleLinkProofAsync(ReceivedPacket received, CancellationToken cancellationToken)
    {
        Link? link;
        lock (_gate) _pending.TryGetValue(Convert.ToHexStringLower(received.Packet.DestinationHash.Span), out link);
        if (link is null)
        {
            return false;
        }

        await ResolvePhysicalLayerAsync(link, received.Packet, cancellationToken).ConfigureAwait(false);
        link.ValidateProof(received);
        return true;
    }

    /// <summary>A packet addressed to one of our active links. Returns true when consumed.</summary>
    internal async ValueTask<bool> HandleLinkPacketAsync(ReceivedPacket received, CancellationToken cancellationToken)
    {
        Link? link;
        lock (_gate) _active.TryGetValue(Convert.ToHexStringLower(received.Packet.DestinationHash.Span), out link);
        if (link is null)
        {
            return false;
        }

        await ResolvePhysicalLayerAsync(link, received.Packet, cancellationToken).ConfigureAwait(false);
        link.Receive(received);
        return true;
    }

    private async ValueTask ResolvePhysicalLayerAsync(Link? link, Packet packet, CancellationToken cancellationToken)
    {
        if (_manager.SharedPhysicalLayerLookup is null || link is not null && !link.TracksPhysicalLayer) return;
        try { await _manager.ResolvePacketPhysicalLayerAsync(packet, cancellationToken).ConfigureAwait(false); }
        catch (OperationCanceledException error) when (!cancellationToken.IsCancellationRequested)
        {
            Report($"Link {link?.LinkIdHex ?? "request"} shared PHY query timed out: {error.Message}");
        }
        catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException or TimeoutException)
        {
            Report($"Link {link?.LinkIdHex ?? "request"} shared PHY query failed: {error.Message}");
        }
    }

    /// <summary>Runs one watchdog pass at <paramref name="now"/> (the background loop calls this every 100 ms).</summary>
    public void Tick(double now)
    {
        foreach (var link in Links)
        {
            try
            {
                link.Tick(now);
            }
            catch (Exception ex)
            {
                Log?.Invoke($"Link {link.LinkIdHex} watchdog error: {ex.Message}");
            }
        }
    }

    private void EnsureStarted()
    {
        lock (_gate)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (_stopping) throw new InvalidOperationException("The link manager is stopping.");
            if (_cts is not null)
            {
                return;
            }

            var cts = new CancellationTokenSource();
            var token = cts.Token;
            _loops = [Task.Run(() => PumpAsync(token)),
                Task.Run(() => ObserverLoopAsync(token)),
                Task.Run(() => WorkLoopAsync(_requests.Reader, _requestSlots, token)),
                Task.Run(() => TickLoopAsync(token))];
            _cts = cts;
        }
    }

    /// <summary>Closes all links and settles their work. New links may be opened after this task completes.</summary>
    public Task StopAsync()
    {
        lock (_gate)
        {
            if (_stopping) return _stopTask!;
            _stopping = true;
            _suspended = true;
            return _stopTask = Task.Run(StopCoreAsync);
        }
    }

    private async Task StopCoreAsync()
    {
        CancellationTokenSource? cts;
        Task[] loops;
        lock (_gate)
        {
            cts = _cts;
            loops = _loops;
        }
        try
        {
            if (cts is not null) CancelOwnedWork(cts, disposeCancellationSource: false);
            try { await Task.WhenAll(loops).ConfigureAwait(false); }
            catch (OperationCanceledException) { }
        }
        finally
        {
            foreach (var link in Links) link.Teardown();
            while (_outbound.Reader.TryRead(out var pending)) pending.Sent?.TrySetCanceled();
            while (_requests.Reader.TryRead(out _)) { }
            Task[] cleanup;
            lock (_gate) cleanup = [.. _requiredCleanup];
            await Task.WhenAll(cleanup).ConfigureAwait(false);
            while (_callbacks.Reader.TryRead(out var callback))
            {
                if (!StartInvocation(callback.Invoke, _observerSlots, out _))
                {
                    callback.Rejected?.Invoke();
                    Report("Link observer concurrency exhausted during shutdown; notification rejected.");
                }
            }
            Task[] executing;
            lock (_gate) executing = [.. _invocations];
            try { await Task.WhenAll(executing).WaitAsync(TimeSpan.FromSeconds(1)).ConfigureAwait(false); }
            catch (TimeoutException)
            {
                Report("Application callbacks remain executing after shutdown; their bounded slots remain reserved until they return.");
            }
            cts?.Dispose();
            lock (_gate)
            {
                _cts = null;
                _loops = [];
                _stopping = false;
            }
        }
    }

    /// <summary>Terminal cleanup; unlike StopAsync, subsequent Connect calls are rejected.</summary>
    public async ValueTask DisposeAsync()
    {
        lock (_gate) _disposed = true;
        await StopAsync().ConfigureAwait(false);
    }

    internal void Report(string message)
    {
        try { Log?.Invoke(message); }
        catch (Exception observer) { System.Diagnostics.Trace.TraceError("Link diagnostic observer failed: {0}; original: {1}", observer, message); }
    }

    private bool StartInvocation(Func<ValueTask> action, SemaphoreSlim slots, out Task task)
    {
        if (!slots.Wait(0))
        {
            task = Task.CompletedTask;
            return false;
        }
        var completion = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        task = completion.Task;
        lock (_gate) _invocations.Add(task);
        _ = Task.Run(async () =>
        {
            try { await action().ConfigureAwait(false); }
            catch (Exception ex) { Report("Link application work failed: " + ex.Message); }
            finally
            {
                lock (_gate) _invocations.Remove(completion.Task);
                slots.Release();
                completion.TrySetResult();
            }
        });
        return true;
    }

    internal void CancelOwnedWork(CancellationTokenSource cancellation, bool disposeCancellationSource = true)
    {
        var task = cancellation.CancelAsync();
        var completion = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        lock (_gate) _invocations.Add(completion.Task);
        _ = ObserveCancellationAsync(task, cancellation, completion, disposeCancellationSource);
    }

    internal void ObserveRequiredCleanup(Task work, string description)
    {
        var completion = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        lock (_gate) _requiredCleanup.Add(completion.Task);
        _ = ObserveOwnedWorkAsync(work, description, completion);
    }

    private async Task ObserveOwnedWorkAsync(Task work, string description, TaskCompletionSource completion)
    {
        try { await work.ConfigureAwait(false); }
        catch (Exception ex) { Report($"Link {description} failed: {ex.Message}"); }
        finally
        {
            lock (_gate) _requiredCleanup.Remove(completion.Task);
            completion.TrySetResult();
        }
    }

    private async Task ObserveCancellationAsync(Task task, CancellationTokenSource cancellation, TaskCompletionSource completion, bool disposeCancellationSource)
    {
        try { await task.ConfigureAwait(false); }
        catch (Exception ex) { Report("Link cancellation callback failed: " + ex.Message); }
        finally
        {
            lock (_gate) _invocations.Remove(completion.Task);
            if (disposeCancellationSource) cancellation.Dispose();
            completion.TrySetResult();
        }
    }

    private async Task PumpAsync(CancellationToken ct)
    {
        try
        {
            await foreach (var (packet, iface, sent, receipt) in _outbound.Reader.ReadAllAsync(ct).ConfigureAwait(false))
            {
                try
                {
                    if (packet.PacketType == PacketType.LinkRequest && Find(Link.LinkIdFromRequest(packet)) is not { Status: LinkStatus.Pending }) continue;
                    receipt?.MarkTransmitting(UnixNow);
                    if (iface is null)
                    {
                        await _router.SendAsync(packet, ct).ConfigureAwait(false);
                    }
                    else if (_manager.IsOutgoing(iface))
                    {
                        await _router.SendLocalToAsync(packet, iface, ct).ConfigureAwait(false);
                    }
                    else if (sent is not null)
                    {
                        throw new IOException("The link packet's interface is not outgoing.");
                    }
                    sent?.TrySetResult();
                }
                catch (OperationCanceledException) when (ct.IsCancellationRequested)
                {
                    sent?.TrySetCanceled(ct);
                    throw;
                }
                catch (Exception ex)
                {
                    sent?.TrySetException(ex);
                    if (packet.PacketType == PacketType.LinkRequest)
                    {
                        var link = Find(Link.LinkIdFromRequest(packet));
                        if (link is { IsInitiator: true, Status: LinkStatus.Pending })
                        {
                            link.FailEstablishment();
                        }
                    }
                    Report($"Could not send link packet: {ex.Message}");
                }
                finally
                {
                    receipt?.StartProofDeadline(UnixNow, Now);
                }
            }
        }
        catch (OperationCanceledException)
        {
        }
    }

    private async Task WorkLoopAsync(ChannelReader<Func<ValueTask>> queue, SemaphoreSlim slots, CancellationToken ct)
    {
        try
        {
            while (await queue.WaitToReadAsync(ct).ConfigureAwait(false))
            {
                await slots.WaitAsync(ct).ConfigureAwait(false);
                slots.Release();
                if (queue.TryRead(out var action) && !StartInvocation(action, slots, out _))
                    Report("Application work concurrency exhausted; queued work rejected.");
            }

        }
        catch (OperationCanceledException)
        {
        }
    }

    private async Task ObserverLoopAsync(CancellationToken ct)
    {
        try
        {
            while (await _callbacks.Reader.WaitToReadAsync(ct).ConfigureAwait(false))
            {
                await _observerSlots.WaitAsync(ct).ConfigureAwait(false);
                _observerSlots.Release();
                if (_callbacks.Reader.TryRead(out var work) && !StartInvocation(work.Invoke, _observerSlots, out _))
                {
                    work.Rejected?.Invoke();
                    Report("Application observer concurrency exhausted; queued work rejected.");
                }
            }
        }
        catch (OperationCanceledException) { }
    }

    private async Task TickLoopAsync(CancellationToken ct)
    {
        using var timer = new PeriodicTimer(TickInterval, _time);
        try
        {
            while (await timer.WaitForNextTickAsync(ct).ConfigureAwait(false))
            {
                Tick(Now);
            }
        }
        catch (OperationCanceledException)
        {
        }
    }
}
