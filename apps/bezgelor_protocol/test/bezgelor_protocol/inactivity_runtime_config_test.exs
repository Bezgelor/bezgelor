defmodule BezgelorProtocol.InactivityRuntimeConfigTest do
  @moduledoc """
  GAME_INACTIVITY_WARNING_SECONDS and GAME_INACTIVITY_LOGOUT_SECONDS: the server starts only with a warning that comes
  before the logout, also when just one of the two is set.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorProtocol.ConnectionLimits

  @runtime Path.expand("../../../../config/runtime.exs", __DIR__)
  @warning "GAME_INACTIVITY_WARNING_SECONDS"
  @logout "GAME_INACTIVITY_LOGOUT_SECONDS"

  setup do
    saved = Map.new([@warning, @logout], &{&1, System.get_env(&1)})
    on_exit(fn -> Enum.each(saved, fn {name, value} -> put_env(name, value) end) end)
  end

  defp put_env(name, nil), do: System.delete_env(name)
  defp put_env(name, value), do: System.put_env(name, value)

  defp limits(warning, logout) do
    put_env(@warning, warning)
    put_env(@logout, logout)

    @runtime
    |> Config.Reader.read!(env: :dev, target: :host)
    |> get_in([:bezgelor_protocol, :connection_limits, :game])
  end

  test "both set, or one that leaves the warning before the logout" do
    assert Enum.sort(limits("60", "120")) ==
             [inactivity_logout_ms: 120_000, inactivity_warning_ms: 60_000]

    assert limits(nil, "3600") == [inactivity_logout_ms: 3_600_000]
    assert limits("600", nil) == [inactivity_warning_ms: 600_000]
  end

  test "a logout that is not after its warning stops the start" do
    for {warning, logout} <- [{nil, "600"}, {nil, "1500"}, {"1800", nil}, {"120", "60"}],
        do: assert_raise(RuntimeError, ~r/#{@logout}/, fn -> limits(warning, logout) end)
  end

  test "the values unset are those the check at the start takes" do
    assert ConnectionLimits.get(:game, :inactivity_warning_ms) == 1_500_000
    assert ConnectionLimits.get(:game, :inactivity_logout_ms) == 1_800_000
  end
end
