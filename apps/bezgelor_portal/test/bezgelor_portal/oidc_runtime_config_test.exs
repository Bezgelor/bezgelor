defmodule BezgelorPortal.OidcRuntimeConfigTest do
  @moduledoc "The OIDC_* variables of config/runtime.exs (docs/design/openid-provider.md, Setup)."
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  @runtime Path.expand("../../../../config/runtime.exs", __DIR__)

  @one %{
    "OIDC_ISSUER" => "https://portal.example.invalid",
    "OIDC_CLIENT_ID" => "dred",
    "OIDC_CLIENT_NAME" => "DRED",
    "OIDC_REDIRECT_URI" => "https://dred.example.invalid/cb",
    "OIDC_CLIENT_SECRET_SHA256" => "aa",
    "OIDC_SIGNING_KEY" => "key"
  }
  @two %{
    "OIDC_CLIENT_2_ID" => "book",
    "OIDC_CLIENT_2_NAME" => "The Book",
    "OIDC_CLIENT_2_REDIRECT_URI" => "https://book.example.invalid/cb",
    "OIDC_CLIENT_2_SECRET_SHA256" => "bb"
  }

  setup do
    saved = ours()
    on_exit(fn -> set(saved) end)
  end

  defp ours,
    do: Map.filter(System.get_env(), fn {name, _} -> String.starts_with?(name, "OIDC_") end)

  defp set(variables) do
    ours() |> Map.keys() |> Enum.each(&System.delete_env/1)
    System.put_env(variables)
  end

  defp provider(variables) do
    set(variables)

    @runtime
    |> Config.Reader.read!(env: :dev, target: :host)
    |> get_in([:bezgelor_portal, :oidc_provider])
  end

  test "one site is set as before, and none is none" do
    assert provider(%{}) == nil

    config = provider(@one)
    assert config[:client_id] == "dred"
    assert config[:client_name] == "DRED"
    assert config[:redirect_uri] == "https://dred.example.invalid/cb"
    assert config[:client_secret_sha256] == "aa"
    assert config[:client_disabled] == false
    assert config[:clients] == []
  end

  test "further sites come in the order of their numbers, with gaps" do
    ten = Map.new(@two, fn {k, v} -> {String.replace(k, "_2_", "_10_"), v <> "x"} end)
    config = @one |> Map.merge(@two) |> Map.merge(ten) |> provider()
    assert config[:client_id] == "dred"

    assert [[_ | _] = second, tenth] = config[:clients]
    assert second[:client_id] == "book"
    assert second[:client_name] == "The Book"
    assert second[:redirect_uri] == "https://book.example.invalid/cb"
    assert second[:client_secret_sha256] == "bb"
    assert second[:disabled] == false
    assert tenth[:client_id] == "bookx"
  end

  test "each site is turned off by its own variable" do
    both = Map.merge(@one, @two)
    config = provider(Map.put(both, "OIDC_CLIENT_2_DISABLED", "true"))
    assert {false, [[{:disabled, true} | _]]} = {config[:client_disabled], config[:clients]}

    config = provider(Map.put(both, "OIDC_CLIENT_DISABLED", "true"))
    assert {true, [[{:disabled, false} | _]]} = {config[:client_disabled], config[:clients]}
  end

  test "half a site, a second one without the first, and the same id twice stop the start" do
    both = Map.merge(@one, @two)

    for name <- Map.keys(@two) do
      half = Map.delete(both, name)
      assert_raise RuntimeError, ~r/OIDC_CLIENT_2_ID/, fn -> provider(half) end
    end

    assert_raise RuntimeError, ~r/set OIDC_ISSUER/, fn -> provider(@two) end

    assert_raise RuntimeError, ~r/same client id/, fn ->
      provider(%{both | "OIDC_CLIENT_2_ID" => "dred"})
    end

    assert_raise RuntimeError, ~r/OIDC_CLIENT_2_DISABLED/, fn ->
      provider(Map.put(both, "OIDC_CLIENT_2_DISABLED", "maybe"))
    end
  end
end
