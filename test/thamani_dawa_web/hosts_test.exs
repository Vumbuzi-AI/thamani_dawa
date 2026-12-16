defmodule ThamaniDawaWeb.HostsTest do
  use ExUnit.Case, async: false

  alias ThamaniDawaWeb.Hosts

  setup do
    original = Application.fetch_env!(:thamani_dawa, Hosts)
    on_exit(fn -> Application.put_env(:thamani_dawa, Hosts, original) end)
    %{original: original}
  end

  defp configure(hosts), do: Application.put_env(:thamani_dawa, Hosts, hosts)

  describe "surface/1" do
    test "classifies the configured hosts" do
      configure(
        app: "thamanidawa.com",
        docs: "docs.thamanidawa.com",
        api: "api.thamanidawa.com",
        sandbox_api: "sandbox-api.thamanidawa.com"
      )

      assert Hosts.surface("thamanidawa.com") == :app
      assert Hosts.surface("docs.thamanidawa.com") == :docs
      assert Hosts.surface("api.thamanidawa.com") == :api
      assert Hosts.surface("sandbox-api.thamanidawa.com") == :sandbox_api
    end

    test "ignores case and a trailing dot" do
      configure(app: "a.test", docs: "docs.a.test", api: "api.a.test", sandbox_api: "s.a.test")

      assert Hosts.surface("DOCS.A.TEST") == :docs
      assert Hosts.surface("api.a.test.") == :api
    end

    test "unknown hosts are the app surface, so unknown hosts keep today's behaviour" do
      configure(app: "a.test", docs: "docs.a.test", api: "api.a.test", sandbox_api: "s.a.test")

      for host <- ["localhost", "127.0.0.1", "thamani.example.fly.dev", "www.a.test", ""] do
        assert Hosts.surface(host) == :app, host
      end

      assert Hosts.surface(nil) == :app
    end

    test "a host that only starts with docs. but is not the configured docs host is not the docs surface" do
      configure(app: "a.test", docs: "docs.a.test", api: "api.a.test", sandbox_api: "s.a.test")

      assert Hosts.surface("docs.evil.test") == :app
    end
  end

  describe "url/2" do
    setup %{original: _} do
      original = Application.get_env(:thamani_dawa, ThamaniDawaWeb.Endpoint)
      on_exit(fn -> Application.put_env(:thamani_dawa, ThamaniDawaWeb.Endpoint, original) end)

      configure(
        app: "thamanidawa.com",
        docs: "docs.thamanidawa.com",
        api: "api.thamanidawa.com",
        sandbox_api: "sandbox-api.thamanidawa.com"
      )

      %{endpoint: original}
    end

    test "an https endpoint url omits the default port", %{endpoint: endpoint} do
      Application.put_env(
        :thamani_dawa,
        ThamaniDawaWeb.Endpoint,
        Keyword.put(endpoint, :url, host: "thamanidawa.com", port: 443, scheme: "https")
      )

      assert Hosts.url(:docs) == "https://docs.thamanidawa.com"
      assert Hosts.url(:api, "/partner/v1") == "https://api.thamanidawa.com/partner/v1"

      assert Hosts.url(:sandbox_api, "/partner/v1") ==
               "https://sandbox-api.thamanidawa.com/partner/v1"
    end

    test "without a configured scheme, SSL-forcing production is https", %{endpoint: endpoint} do
      Application.put_env(
        :thamani_dawa,
        ThamaniDawaWeb.Endpoint,
        endpoint
        |> Keyword.delete(:url)
        |> Keyword.put(:force_ssl, rewrite_on: [:x_forwarded_proto])
      )

      assert Hosts.url(:docs) == "https://docs.thamanidawa.com"
    end

    test "dev keeps http and its port", %{endpoint: endpoint} do
      Application.put_env(
        :thamani_dawa,
        ThamaniDawaWeb.Endpoint,
        endpoint |> Keyword.put(:url, host: "localhost") |> Keyword.delete(:force_ssl)
      )

      assert Hosts.url(:docs, "/") == "http://docs.thamanidawa.com:5780/"
    end
  end

  describe "redirect_developers?/0" do
    test "is off unless configured" do
      configure(app: "a", docs: "docs.a", api: "b", sandbox_api: "c")
      refute Hosts.redirect_developers?()

      configure(app: "a", docs: "docs.a", api: "b", sandbox_api: "c", redirect_developers: true)
      assert Hosts.redirect_developers?()
    end
  end

  test "the runtime config provides all four surfaces" do
    for surface <- Hosts.surfaces() do
      assert is_binary(Hosts.host(surface)) and Hosts.host(surface) != ""
    end
  end
end
