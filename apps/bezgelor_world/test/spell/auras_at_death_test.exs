defmodule BezgelorWorld.Spell.AurasAtDeathTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal({:aura, spell4_id}, guid, _ctx), do: [{:apply_aura, guid, spell4_id}]
  def on_signal(:kill, guid, _ctx), do: [{:hurt, guid, 200_000_000, nil}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Spell.AurasAtDeathTest do
  @moduledoc """
  GitHub #1828: a used Flask of Experience (Item2 31443, Spell4 52848 "Housing - Flask - Experience", a 4 hour
  RewardPropertyModifier of +0.1 experience) was gone after the player died: death ended every timed aura. A
  reward bonus now stays through death (`BezgelorWorld.Spell.Auras.ends_on_death?/1`); other timed auras still end.
  GitHub #2921: a Provisionary mount licence ended with its player's death too, with time left on the licence, and
  the rental mount could not be summoned until the next zone entry. Its buff stays now.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorDb.CharacterBuffs
  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Spell.AurasAtDeathTest.Driver

  @flask 52_848
  # A timed buff with no reward bonus: "Housing Warhorn Buff - Grit increase".
  @timed_buff 63_543
  # "[Rental Mount] Velocirex Buff Only", two hours.
  @licence 77_501

  test "the rule: a timed aura ends at death unless it is a reward bonus" do
    assert Auras.ends_on_death?(%{spell4_id: 1, expires_at: 10})
    refute Auras.ends_on_death?(%{spell4_id: @flask, expires_at: 10, reward_bonus: {1, 0.1}})
    refute Auras.ends_on_death?(%{spell4_id: 2, expires_at: nil})
    refute Auras.ends_on_death?(%{spell4_id: 2, expires_at: nil, persistence: [903]})
    # The Engineer's "While between ? and ? Volatility" buffs.
    assert Auras.ends_on_death?(%{spell4_id: 57_404, expires_at: nil, persistence: [38_897]})
  end

  test "the rule: a mount licence outlasts death, whichever of its spells gave it" do
    for spell4_id <- CharacterBuffs.licences() do
      refute Auras.ends_on_death?(%{spell4_id: spell4_id, expires_at: 10})
    end
  end

  test "a player who dies keeps the flask's experience bonus and loses another timed buff" do
    zone = start_zone(scripts: [{:map, :all, Driver, nil}])
    guid = enter(zone, connection(), position: {0.0, 0.0, 0.0}, health: 1_000)
    collect_packets(200)

    for spell <- [@flask, @timed_buff], do: signal(zone, {:aura, spell}, guid)

    assert eventually(
             fn -> MapSet.subset?(MapSet.new([@flask, @timed_buff]), spells(zone, guid)) end,
             3_000
           )

    signal(zone, :kill, guid)
    assert eventually(fn -> not MapSet.member?(spells(zone, guid), @timed_buff) end, 3_000)
    assert MapSet.member?(spells(zone, guid), @flask)
  end

  test "a player who dies keeps the time left on a mount licence" do
    zone = start_zone(scripts: [{:map, :all, Driver, nil}])
    guid = enter(zone, connection(), position: {0.0, 0.0, 0.0}, health: 1_000)
    collect_packets(200)

    for spell <- [@licence, @timed_buff], do: signal(zone, {:aura, spell}, guid)

    assert eventually(
             fn -> MapSet.subset?(MapSet.new([@licence, @timed_buff]), spells(zone, guid)) end,
             3_000
           )

    signal(zone, :kill, guid)
    assert eventually(fn -> not MapSet.member?(spells(zone, guid), @timed_buff) end, 3_000)
    assert MapSet.member?(spells(zone, guid), @licence)
  end

  defp signal(zone, name, data), do: Instance.scripts(zone, {:signal_maps, name, data})

  defp spells(zone, guid) do
    {world_id, instance_id} = zone
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))
    auras = get_in(state, [Access.key(:player_info), guid, :auras]) || %{}
    MapSet.new(Map.values(auras), & &1.spell4_id)
  end
end
