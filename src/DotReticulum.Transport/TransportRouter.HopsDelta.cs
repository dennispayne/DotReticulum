using System.Security.Cryptography;
using DotReticulum.Core;

namespace DotReticulum.Transport;

/// <summary>Upstream <c>local_hops_delta</c> (Transport.py should_apply_delta / mangle_hops and their call sites).</summary>
public sealed partial class TransportRouter
{
    /// <summary>The configured hop delta; zero when disabled.</summary>
    public byte LocalHopsDelta => _options.LocalHopsDelta;

    /// <summary>Whether initiated links signal the next hop's hardware MTU (upstream <c>link_mtu_discovery</c>).</summary>
    public bool LinkMtuDiscovery => _options.LinkMtuDiscovery;

    /// <summary>Upstream <c>(os.urandom(1)[0] % 6) + 2</c>: a random delta in the range 2..7.</summary>
    public static byte GenerateLocalHopsDelta()
    {
        Span<byte> random = stackalloc byte[1];
        RandomNumberGenerator.Fill(random);
        return (byte)((random[0] % 6) + 2);
    }

    /// <summary>
    /// Upstream <c>Transport.should_apply_delta</c>. Its <c>is_shared_instance</c> exclusion (the shared-instance listener)
    /// needs no check here: a spawning listener is never a send target; its accepted clients are local client interfaces.
    /// </summary>
    internal bool ShouldApplyHopsDelta(Packet packet, IPacketInterface iface) =>
        _options.LocalHopsDelta != 0 && !IsSharedClient && packet.Hops == 0
        && packet.DestinationType is not (DestinationType.Plain or DestinationType.Group)
        && !IsLocalClientInterface(iface);

    /// <summary>
    /// Upstream <c>Transport.mangle_hops</c>: replaces the hop byte, or for <paramref name="transportInsert"/> also sets
    /// HEADER_2/TRANSPORT in the flags and inserts this instance's transport id.
    /// </summary>
    internal byte[] MangleHops(ReadOnlySpan<byte> raw, byte hops, bool transportInsert = false)
    {
        if (!transportInsert)
        {
            var mangled = raw.ToArray();
            mangled[1] = hops;
            return mangled;
        }

        var inserted = new byte[raw.Length + Destination.HashLength];
        inserted[0] = (byte)(raw[0] | ((int)HeaderType.Header2 << 6) | ((int)TransportType.Transport << 4));
        inserted[1] = hops;
        TransportId.CopyTo(inserted.AsSpan(2));
        raw[2..].CopyTo(inserted.AsSpan(2 + Destination.HashLength));
        return inserted;
    }

    /// <summary>The wire bytes for a locally originated packet broadcast on <paramref name="iface"/> (upstream outbound broadcast branch).</summary>
    private byte[] BroadcastBytes(Packet packet, IPacketInterface iface)
    {
        var raw = packet.ToArray();
        if (!ShouldApplyHopsDelta(packet, iface)) return raw;
        return MangleHops(raw, _options.LocalHopsDelta,
            transportInsert: packet.PacketType == PacketType.Announce && packet.HeaderType == HeaderType.Header1);
    }

    /// <summary>Sends a locally originated packet on one interface, applying the hop delta when upstream would.</summary>
    internal ValueTask SendLocalToAsync(Packet packet, IPacketInterface iface, CancellationToken cancellationToken) =>
        _manager.SendRawToAsync(BroadcastBytes(packet, iface), iface, cancellationToken);

    /// <summary>Broadcasts a locally originated packet on every outgoing interface, applying the hop delta per interface.</summary>
    private ValueTask BroadcastLocalAsync(Packet packet, CancellationToken cancellationToken) =>
        _options.LocalHopsDelta == 0
            ? _manager.SendAsync(packet, cancellationToken)
            : _manager.SendPerInterfaceAsync(packet, BroadcastBytes, cancellationToken);
}
