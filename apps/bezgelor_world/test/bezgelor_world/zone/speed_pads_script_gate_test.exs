defmodule BezgelorWorld.Zone.SpeedPadsScriptGateTest do
  @moduledoc """
  A speed pad that a script opens (the Shop's pad, Creature2 68923, `script_opened` in
  `speed_pads.json`) gives its boost only while a running script says it is open. With no script
  running it is closed: the pad stands in the mall whether or not its station runs. Every other pad
  is open as before.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.{ScriptHooks, Scripts, SpeedPads}

  @shop BezgelorWorld.Scripts.Winterfest.ShopTillYouDrop
  @shop_pad 68_923
  # An ordinary on-foot pad (a hoverboard course's): no script opens it.
  @ordinary_pad 73_461

  test "the Shop's pad is a script-opened pad in the record; an ordinary pad is not" do
    assert SpeedPads.record(@shop_pad)[:script_opened] == true
    refute SpeedPads.record(@ordinary_pad)[:script_opened]
  end

  test "with no script running, the Shop's pad is closed" do
    refute ScriptHooks.pad_open?(%{}, @shop_pad),
           "the pad answered open with no station running"

    refute ScriptHooks.pad_open?(%{scripts: %Scripts{instances: %{}}}, @shop_pad)
  end

  test "a running station opens its pad only while its state says the station is open" do
    open = %{
      scripts: %Scripts{instances: %{{:public_event, 679, @shop} => %{state: %{lit: true}}}}
    }

    shut = %{
      scripts: %Scripts{instances: %{{:public_event, 679, @shop} => %{state: %{lit: false}}}}
    }

    assert ScriptHooks.pad_open?(open, @shop_pad)
    refute ScriptHooks.pad_open?(shut, @shop_pad)
  end

  test "with no script running, the Shop's pad stays closed; an ordinary pad is open as before" do
    assert SpeedPads.open?(%{}, %{creature_id: @shop_pad, script_opened: true}) == false
    assert SpeedPads.open?(%{}, %{creature_id: @ordinary_pad, script_opened: false}) == true
    assert SpeedPads.open?(%{}, %{creature_id: @ordinary_pad}) == true
  end
end
