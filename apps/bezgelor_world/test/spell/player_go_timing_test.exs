defmodule BezgelorWorld.Spell.PlayerGoTimingTest do
  @moduledoc """
  When a player's ServerSpellGo goes out (`Spell.Caster`, `early_go?/2`). A player's own press
  goes off at once and its hits keep their time (the weapon trail and the swing sound play with
  the swing); a spell set off for the player (a proxy, a proc, a periodic proxy, a designed link:
  `user_initiated: false`) waits for its Spell4Effects delayTime as before 1.1.1, because that
  delay is when its rows are due and only the hits, heals and proxies were held back for an early
  Go.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  # Kick (Warrior, Spell4Base 38017; tier 1 Spell4 58591): its rows wait 166 ms (delayTime).
  @kick 38017
  @kick_delay 166
  # "Engineer - Stance Toggle - Remove Offense Stance" (Spell4 50203): two RemoveAura rows, each
  # 300 ms after the cast goes off; a stance change sets it off, nobody presses it.
  @remove_stance 50203
  @remove_stance_delay 300
  # "Medic - Core Decay" (Spell4 42578): one VitalModifier row, every 3 s and 3 s late.
  @core_decay 42578

  @unit %{
    guid: 0x2000_0001,
    type: :player,
    entity_type: 20,
    position: {100.0, 0.0, 100.0},
    rotation: {1.5, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 166,
    level: 6,
    health: 600,
    max_health: 600,
    shield: 0,
    max_shield: 0,
    properties: PlayerProperties.base(1, 6),
    alive?: true,
    class: 1,
    race: 1,
    sex: 0,
    vitals: %{},
    abilities: [],
    action_set: [],
    auras: []
  }

  # When the cast's (single) execution, and with it its ServerSpellGo, is scheduled.
  defp go_at(request) do
    {_caster, actions} = Caster.cast(Caster.new(), request, @unit, 0)
    [delay] = for {:schedule, delay, _id} <- actions, do: delay
    delay
  end

  test "a player's press goes off at once (Kick)" do
    assert go_at(%{spell4_base_id: @kick}) == 0
  end

  test "a spell set off for the player waits for its delay, as before 1.1.1" do
    assert go_at(%{spell4_id: @remove_stance, user_initiated: false}) == @remove_stance_delay
  end

  test "a row that ticks waits its delay by itself, not with its spell" do
    assert go_at(%{spell4_id: @core_decay, user_initiated: false}) == 0
  end

  test "a creature's cast waits" do
    creature = %{@unit | type: :creature, entity_type: 0, guid: 0x4000_0001}
    {_caster, actions} = Caster.cast(Caster.new(), %{spell4_id: @remove_stance}, creature, 0)
    assert [@remove_stance_delay] = for({:schedule, delay, _id} <- actions, do: delay)
  end
end
