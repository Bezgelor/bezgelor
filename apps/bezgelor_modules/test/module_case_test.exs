defmodule Bezgelor.ModuleCaseTest do
  use Bezgelor.ModuleCase, module: BezgelorMod.XpRates

  alias Bezgelor.Hooks.{Fixtures, XpAward}

  defp kill, do: XpAward.new(100, 2)

  test "the module starts disabled and leaves values alone" do
    assert_unchanged(:xp_award, kill())
  end

  test "an enabled module filters with the settings given" do
    enable_module(realm_rate: 3.0)
    assert %XpAward{amount: 300} = filter(:xp_award, kill())
    assert module_settings().realm_rate == 3.0
  end

  test "disabling puts the value back" do
    enable_module(realm_rate: 3.0)
    disable_module()
    assert_unchanged(:xp_award, kill())
  end

  test "changing a setting of a module without on_settings_changed/2 logs no error" do
    enable_module()

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        :ok = Bezgelor.Modules.put_setting(:xp_rates, :realm_rate, 2.0)
      end)

    refute log =~ "on_settings_changed"
  end

  test "a setting outside its bounds is refused" do
    assert {:error, _} = Bezgelor.Modules.put_setting(:xp_rates, :realm_rate, 99.0)
  end

  test "the cleanup puts back the module list and empties the dispatch table" do
    enable_module(realm_rate: 3.0)
    assert Bezgelor.Hooks.any?(:xp_award)
    previous = Application.get_env(:bezgelor_modules, :modules)

    try do
      Bezgelor.ModuleCase.restore([:previous_list])
      assert Application.get_env(:bezgelor_modules, :modules) == [:previous_list]
      refute Bezgelor.Hooks.any?(:xp_award)
    after
      Application.put_env(:bezgelor_modules, :modules, previous)
    end
  end

  test "the fixtures run through the module without changing their struct" do
    enable_module(realm_rate: 2.0)
    for award <- Fixtures.payloads(:xp_award), do: assert(%XpAward{} = filter(:xp_award, award))
  end
end
