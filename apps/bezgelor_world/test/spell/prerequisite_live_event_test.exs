defmodule BezgelorWorld.Spell.PrerequisiteLiveEventTest do
  @moduledoc """
  Prerequisite type 167 (LiveEvent167): the live event whose client id is `objectId` is on (Equal) or off
  (NotEqual). Prerequisites 40058 and 40059, the Winterfest skybox rows of spells 83708 (Thayd, zone 122)
  and 83709 (Illium, zone 2191), name client id 14, which Winterfest carries. Rows that name another event
  of ours (8 Shade's Eve, 52 the Hoverboard zPrix Invitational, 100 Residence Renovation) are read the same
  way; those that name an id no event of ours carries (6, 23, 82) stay unhandled.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Spell.Prerequisite

  @thayd 122
  @illium 2191

  setup do
    before = Application.get_env(:bezgelor_world, :live_event_overrides, %{})
    on_exit(fn -> Application.put_env(:bezgelor_world, :live_event_overrides, before) end)
    :ok
  end

  defp overrides(map), do: Application.put_env(:bezgelor_world, :live_event_overrides, map)

  defp met?(id, zone), do: Prerequisite.met?(id, %{world_zone_id: zone})

  test "the Winterfest skybox rows hold in their own zone while Winterfest is on" do
    overrides(%{"winterfest" => :on})
    assert met?(40_058, @thayd)
    assert met?(40_059, @illium)
    refute met?(40_058, @illium)
    refute met?(40_059, @thayd)
  end

  test "the Winterfest skybox rows do not hold while Winterfest is off" do
    overrides(%{"winterfest" => :off})
    refute met?(40_058, @thayd)
    refute met?(40_059, @illium)
  end

  test "the live event condition is read from its own row, as Equal" do
    overrides(%{"winterfest" => :on})
    # 40057 is Winterfest's own row (type 167, objectId 14, Equal, no zone condition).
    assert {:ok, 0, [{{167, 1, 14, 0}, true}]} = Prerequisite.trace(40_057, %{})

    overrides(%{"winterfest" => :off})
    assert {:ok, 0, [{{167, 1, 14, 0}, false}]} = Prerequisite.trace(40_057, %{})
  end

  test "another event of ours is known too: its row holds with that event, not with Winterfest" do
    # 34134 is SE14's Thayd skybox: its condition names client id 8, Shade's Eve.
    overrides(%{"winterfest" => :on, "shades_eve" => :off})

    assert {:ok, 0, [{{167, 1, 8, 0}, false}, {{26, 1, 0, 122}, true}]} =
             Prerequisite.trace(34_134, %{world_zone_id: @thayd})

    refute met?(34_134, @thayd)

    overrides(%{"winterfest" => :off, "shades_eve" => :on})
    assert met?(34_134, @thayd)
    refute met?(34_134, @illium)
  end

  test "a live event id none of ours carries stays unhandled, whatever is on" do
    overrides(%{"winterfest" => :on, "shades_eve" => :on})

    # 41867 is the one row that names client id 23, which no event of ours carries.
    assert {:ok, 0, [{{167, 1, 23, 0}, :unhandled}]} = Prerequisite.trace(41_867, %{})
    refute met?(41_867, @thayd)
  end

  test "the live event API answers by client id" do
    overrides(%{"winterfest" => :on, "shades_eve" => :off})
    assert LiveEvents.known_live_event_id?(14)
    assert LiveEvents.known_live_event_id?(8)
    refute LiveEvents.known_live_event_id?(23)
    assert LiveEvents.live_event_active?(14)
    refute LiveEvents.live_event_active?(8)
    refute LiveEvents.live_event_active?(999)

    overrides(%{"winterfest" => :off})
    refute LiveEvents.live_event_active?(14)
  end

  test "the SuperMall carries the same client id as Winterfest" do
    overrides(%{"winterfest" => :off, "supermall" => :on})
    assert LiveEvents.live_event_active?(14)
    assert met?(40_058, @thayd)
  end
end
