using System.Net;
using System.Net.Sockets;
using DotReticulum.Applications.Rnsd;
using DotReticulum.Applications.Runtime;
using DotReticulum.Interfaces;

namespace DotReticulum.Applications.Tests;

// RNS 1.5.7 a29bfb51c468945c96a1ee22cae0114e993e2391, Reticulum.py: local_hops_delta (517-519, as_bool; Transport.py:337
// draws 2..7), link_mtu_discovery (544-547, as_bool, default True; Link.py:307) and force_shared_instance_bitrate
// (573-575, as_int; applied to the shared-instance LocalInterface at 404-406 and 431-432).
[Trait("Category", "Integration")]
public sealed class ReticulumTransportOptionTests
{
    [Theory]
    [InlineData("", false, true)]
    [InlineData("local_hops_delta = Yes", true, true)]
    [InlineData("local_hops_delta = off", false, true)]
    [InlineData("link_mtu_discovery = No", false, false)]
    [InlineData("link_mtu_discovery = true\nlocal_hops_delta = 1", true, true)]
    public void ParsesUpstreamBooleanOptions(string setting, bool hopsDelta, bool mtuDiscovery)
    {
        var config = RnsdConfigParser.Parse($"[reticulum]\n{setting}\n");
        Assert.Equal(hopsDelta, config.LocalHopsDelta);
        Assert.Equal(mtuDiscovery, config.LinkMtuDiscovery);
    }

    [Theory]
    [InlineData("local_hops_delta = sometimes", "local_hops_delta")]
    [InlineData("link_mtu_discovery = 2", "link_mtu_discovery")]
    public void RejectsNonBooleanValues(string setting, string key) =>
        Assert.Contains(key, Assert.Throws<FormatException>(() => RnsdConfigParser.Parse($"[reticulum]\n{setting}\n")).Message);

    [Theory]
    [InlineData("", null)]
    [InlineData("force_shared_instance_bitrate = 9600", 9600L)]
    [InlineData("force_shared_instance_bitrate =  +1_000_000 ", 1_000_000L)]
    public void ParsesForcedSharedInstanceBitrateAsPythonInteger(string setting, long? expected) =>
        Assert.Equal(expected, RnsdConfigParser.Parse($"[reticulum]\n{setting}\n").SharedInstance.ForcedBitrate);

    [Theory]
    [InlineData("9600.5")]
    [InlineData("fast")]
    [InlineData("1__000")]
    [InlineData("_1000")]
    [InlineData("0")]
    [InlineData("-9600")]
    [InlineData("99999999999999999999")]
    public void RejectsInvalidOrNonPositiveForcedBitrate(string value) =>
        Assert.Contains("force_shared_instance_bitrate",
            Assert.Throws<FormatException>(() => RnsdConfigParser.Parse($"[reticulum]\nforce_shared_instance_bitrate = {value}\n")).Message);

    [Fact]
    public async Task MeshChatStyleConfigurationStartsWithARandomUpstreamDeltaAndMtuSetting()
    {
        var root = Path.Combine(Path.GetTempPath(), "dotreticulum-hops-delta-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var config = RnsdConfigParser.Parse("""
                [reticulum]
                share_instance = no
                local_hops_delta = Yes
                link_mtu_discovery = No
                """);
            await using var host = RnsdHost.Create(config, Path.Combine(root, "transport_identity"), (_, _) => { });
            Assert.InRange(host.Router.LocalHopsDelta, (byte)2, (byte)7);
            Assert.False(host.Router.LinkMtuDiscovery);

            await using var standard = RnsdHost.Create(RnsdConfigParser.Parse("[reticulum]\nshare_instance = no\n"),
                Path.Combine(root, "standard_identity"), (_, _) => { });
            Assert.Equal(0, standard.Router.LocalHopsDelta);
            Assert.True(standard.Router.LinkMtuDiscovery);
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [Fact]
    public async Task ForcedBitrateIsAppliedToTheOwnedSharedInstanceBearer()
    {
        await using var session = await SharedInstanceSession.OpenAsync(new SharedInstanceOptions
        {
            InstancePort = FreePort(),
            ControlPort = FreePort(),
            RequireOwner = true,
            ForcedBitrate = 9600,
        });
        var server = Assert.IsType<LocalSharedServerInterface>(session.Bearer);
        Assert.Equal(9600, server.Bitrate);
        Assert.Equal(9600, server.ForcedBitrate);
    }

    private static int FreePort()
    {
        using var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        return ((IPEndPoint)listener.LocalEndpoint).Port;
    }
}
