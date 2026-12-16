using System.Security.Cryptography;
using Xunit;

namespace ZitadelBootstrap.Tests;

public sealed class CommandTests
{
    [Fact]
    public async Task Dry_run_lists_instances_without_reading_owner_or_system_credentials_or_creating_http()
    {
        var domains = new Dictionary<string, string>
        {
            ["ZITADEL_DOMAIN_NAJTANSZAPLANSZA"] = "login.najtanszaplansza.pl",
            ["ZITADEL_DOMAIN_AURASTREAM"] = "login.aurastream.example",
        };
        var reads = new List<string>();
        var output = new StringWriter();

        var exitCode = await BootstrapCommand.RunAsync(
            ["--config", "instances.json", "--dry-run"],
            new CommandDependencies(
                name => domains.TryGetValue(name, out var value)
                    ? value
                    : throw new Xunit.Sdk.XunitException($"Dry-run must not read '{name}'."),
                path => { reads.Add(path); return File.ReadAllText(path); },
                () => throw new Xunit.Sdk.XunitException("Dry-run must not create an HTTP client."),
                output));

        Assert.Equal(0, exitCode);
        Assert.Equal(["instances.json"], reads);
        Assert.Equal(
            "najtanszaplansza login.najtanszaplansza.pl instanceId=(dry-run) created" + Environment.NewLine +
            "aurastream login.aurastream.example instanceId=(dry-run) created" + Environment.NewLine,
            output.ToString());
    }

    [Fact]
    public async Task Apply_outputs_only_instance_reconciliation_fields()
    {
        var output = new StringWriter();
        var environment = RequiredApplyEnvironment();

        var exitCode = await BootstrapCommand.RunAsync(
            ["--config", "instances.json"],
            new CommandDependencies(
                environment.GetValueOrDefault,
                path => path == "key.pem" ? GeneratedTestPrivateKey() : File.ReadAllText(path),
                () => new HttpClient(new StaticResponseHandler("""{ "result": [{ "id": "instance-123", "name": "najtanszaplansza", "domains": [{ "domain": "login.najtanszaplansza.pl" }] }, { "id": "instance-456", "name": "Aurastream", "domains": [{ "domain": "login.aurastream.example" }] }] }""")),
                output));

        Assert.Equal(0, exitCode);
        Assert.Equal(
            "najtanszaplansza login.najtanszaplansza.pl instanceId=instance-123 unchanged" + Environment.NewLine +
            "aurastream login.aurastream.example instanceId=instance-456 unchanged" + Environment.NewLine,
            output.ToString());
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Apply_redacts_transport_and_timeout_failures(bool timeout)
    {
        var output = new StringWriter();
        var exitCode = await BootstrapCommand.RunAsync(
            ["--config", "instances.json"],
            new CommandDependencies(
                RequiredApplyEnvironment().GetValueOrDefault,
                path => path == "key.pem" ? GeneratedTestPrivateKey() : File.ReadAllText(path),
                () => new HttpClient(new ThrowingHandler(timeout)),
                output));

        Assert.Equal(3, exitCode);
        Assert.Equal("System API request failed." + Environment.NewLine, output.ToString());
    }

    [Fact]
    public async Task Apply_rejects_a_system_user_other_than_system_bootstrap_before_http()
    {
        var environment = RequiredApplyEnvironment();
        environment["ZITADEL_SYSTEM_USER"] = "another-system-user";
        var output = new StringWriter();

        var exitCode = await BootstrapCommand.RunAsync(
            ["--config", "instances.json"],
            new CommandDependencies(
                environment.GetValueOrDefault,
                path => path == "instances.json"
                    ? File.ReadAllText(path)
                    : throw new Xunit.Sdk.XunitException($"Unexpected file read '{path}'."),
                () => throw new Xunit.Sdk.XunitException("Invalid subject created HTTP."),
                output));

        Assert.Equal(2, exitCode);
        Assert.Equal("Invalid bootstrap input or configuration." + Environment.NewLine, output.ToString());
    }

    [Fact]
    public async Task Apply_redacts_machine_credentials_echoed_by_the_system_api()
    {
        var output = new StringWriter();
        var exitCode = await BootstrapCommand.RunAsync(
            ["--config", "instances.json"],
            new CommandDependencies(
                RequiredApplyEnvironment().GetValueOrDefault,
                path => path == "key.pem" ? GeneratedTestPrivateKey() : File.ReadAllText(path),
                () => new HttpClient(new ErrorResponseHandler()),
                output));

        Assert.Equal(3, exitCode);
        Assert.Equal("System API request failed." + Environment.NewLine, output.ToString());
        Assert.DoesNotContain("secret", output.ToString(), StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("token", output.ToString(), StringComparison.OrdinalIgnoreCase);
    }

    [Theory]
    [InlineData("ZITADEL_SYSTEM_PRIVATE_KEY_FILE", null)]
    [InlineData("ZITADEL_SYSTEM_URL", "http://zitadel.example")]
    [InlineData("ZITADEL_OWNER_NAJTANSZAPLANSZA_USERNAME", null)]
    [InlineData("ZITADEL_OWNER_NAJTANSZAPLANSZA_EMAIL", null)]
    [InlineData("ZITADEL_OWNER_NAJTANSZAPLANSZA_FIRST_NAME", null)]
    [InlineData("ZITADEL_OWNER_NAJTANSZAPLANSZA_LAST_NAME", null)]
    [InlineData("ZITADEL_OWNER_NAJTANSZAPLANSZA_PASSWORD", null)]
    public async Task Apply_refuses_invalid_or_missing_required_input_before_creating_http(string variable, string? value)
    {
        var environment = RequiredApplyEnvironment();
        environment[variable] = value!;
        var output = new StringWriter();

        var exitCode = await BootstrapCommand.RunAsync(
            ["--config", "instances.json"],
            new CommandDependencies(
                environment.GetValueOrDefault,
                File.ReadAllText,
                () => throw new Xunit.Sdk.XunitException("Invalid input must not create an HTTP client."),
                output));

        Assert.Equal(2, exitCode);
        Assert.DoesNotContain("owner-password", output.ToString(), StringComparison.OrdinalIgnoreCase);
    }

    private static Dictionary<string, string> RequiredApplyEnvironment() => new()
    {
        ["ZITADEL_DOMAIN_NAJTANSZAPLANSZA"] = "login.najtanszaplansza.pl",
        ["ZITADEL_DOMAIN_AURASTREAM"] = "login.aurastream.example",
        ["ZITADEL_SYSTEM_URL"] = "https://zitadel.example",
        ["ZITADEL_SYSTEM_USER"] = "system-bootstrap",
        ["ZITADEL_SYSTEM_PRIVATE_KEY_FILE"] = "key.pem",
        ["ZITADEL_OWNER_NAJTANSZAPLANSZA_USERNAME"] = "najtanszaplansza-owner",
        ["ZITADEL_OWNER_NAJTANSZAPLANSZA_EMAIL"] = "owner@najtanszaplansza.pl",
        ["ZITADEL_OWNER_NAJTANSZAPLANSZA_FIRST_NAME"] = "najtanszaplansza",
        ["ZITADEL_OWNER_NAJTANSZAPLANSZA_LAST_NAME"] = "Owner",
        ["ZITADEL_OWNER_NAJTANSZAPLANSZA_PASSWORD"] = "secret",
        ["ZITADEL_OWNER_AURASTREAM_USERNAME"] = "aurastream-owner",
        ["ZITADEL_OWNER_AURASTREAM_EMAIL"] = "owner@aurastream.example",
        ["ZITADEL_OWNER_AURASTREAM_FIRST_NAME"] = "Aurastream",
        ["ZITADEL_OWNER_AURASTREAM_LAST_NAME"] = "Owner",
        ["ZITADEL_OWNER_AURASTREAM_PASSWORD"] = "secret",
    };

    private static string GeneratedTestPrivateKey()
    {
        using var rsa = RSA.Create(2048);
        return rsa.ExportRSAPrivateKeyPem();
    }

    private sealed class StaticResponseHandler(string json) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            Task.FromResult(new HttpResponseMessage(System.Net.HttpStatusCode.OK) { Content = new StringContent(json) });
    }

    private sealed class ThrowingHandler(bool timeout) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            timeout
                ? Task.FromException<HttpResponseMessage>(new TaskCanceledException("secret timeout detail"))
                : Task.FromException<HttpResponseMessage>(new HttpRequestException("secret transport detail"));
    }

    private sealed class ErrorResponseHandler : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            Task.FromResult(new HttpResponseMessage(System.Net.HttpStatusCode.Forbidden)
            {
                Content = new StringContent("""{ "code": 7, "message": "secret owner password and bearer token" }"""),
            });
    }
}
