defmodule BezgelorWorld.Challenges.HearYeHearYeTest.Commoner do
  @moduledoc false
  use BezgelorWorld.Script

  # A Lightreach Commoner, 4 m from where the player enters.
  @impl true
  def on_add_to_map(%{type: :player}, _ctx), do: [{:spawn, 31_431, {4.0, 0.0, 0.0}}]
  def on_add_to_map(_entity, _ctx), do: :ok
end

defmodule BezgelorWorld.Challenges.HearYeHearYeTest do
  @moduledoc """
  GitHub #2367: "Hear Ye, Hear Ye" (challenge 457, Ellevar, the Dominion start) is an Ability
  challenge: it counts casts of its target Spell4 35155, whose Spell4Base 20896 is named "Vigilant
  Bell" and whose progress text reads "Use the Vigilant Bell on Lightreach Commoners around town".
  The report (2830, a level 15 Dominion Medic) says the item in the inventory cannot be used.

  A type-1 challenge hands the player its spell with ServerQuestSpellShortcut, reason 4 with the
  challenge id as its source. The challenge tracker gives its spell button the challenge
  (ChallengeTracker.lua: `wndChallengeSpell:SetContentId(clgChallenge)`), the client makes that
  button a `TSCBar` one (WildStar64.exe `0x6ca6fc`) and looks its spell up by reason 4 and the
  challenge id (`0x6c580c`, `0x3ba420`). A press casts it with ClientCastObjectiveAbility (0x009D).

  1.2.5 sent reason 0, a path mission's, and it was withdrawn: the client's handler (`0x1403b9fb0`)
  fires `PlayerPathMissionUpdate` for every reason-0 add or removal with the path mission of the
  source id (`0x140491c60`), nil for a challenge id, and the ZoneMap, MiniMap, PathTracker and
  FloatText add-ons raise Lua errors on it. The handler has no such event for reason 4.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Challenge

  @hear_ye 457
  @vigilant_bell 35_155
  # Lightreach (Ellevar, world 22): WorldZone 327, the challenge's area.
  @lightreach 327

  @moduletag timeout: 120_000

  defp join(zone) do
    guid =
      enter(zone, connection(),
        id: 79_000 + System.unique_integer([:positive]),
        position: {0.0, 0.0, 0.0},
        character: [level: 15, faction_id: 166]
      )

    # A fresh world (no static spawns): the challenge is unlocked and started as the GM path does,
    # which skips the area and start-location checks, so the zone matters only to exist.
    assert activity(zone, {:challenge, guid, :unlock, @hear_ye, 1}) == :ok
    guid
  end

  defp count(zone, guid) do
    case activity(zone, {:player_challenges, guid}).challenges.active[@hear_ye] do
      %{count: n} -> n
      nil -> nil
    end
  end

  defp shortcut(data) do
    {:ok, spell, r} = PacketReader.read_bits(PacketReader.new(data), 18)
    {:ok, reason, r} = PacketReader.read_bits(r, 3)
    {:ok, source, r} = PacketReader.read_uint32(r)
    {:ok, add, _} = PacketReader.read_bits(r, 1)
    %{spell: spell, reason: reason, source: source, add: add == 1}
  end

  defp shortcuts(packets),
    do: for({:server_quest_spell_shortcut, data} <- packets, do: shortcut(data))

  setup do
    {:ok, zone: start_zone()}
  end

  test "the client tables make 457 the Ability challenge of the Vigilant Bell" do
    info = Challenge.info(@hear_ye)
    assert info.type == 1
    assert info.target == @vigilant_bell
    assert info.zone_id == 37
    assert info.restriction_zone == @lightreach
    assert info.tiers == [12]
  end

  test "the challenge tracker gets the bell when the challenge starts and loses it when it ends",
       %{zone: zone} do
    guid = join(zone)
    _ = Instance.info(zone)
    assert shortcuts(collect_packets(300)) == []

    # Reason 4, a challenge: any other reason leaves the tracker's button empty, and reason 0 makes
    # the client's map and path add-ons raise errors. One packet each way.
    assert activity(zone, {:challenge, guid, :activate, @hear_ye, 1}) == :ok

    assert shortcuts(collect_packets_for(1_000)) == [
             %{spell: @vigilant_bell, reason: 4, source: @hear_ye, add: true}
           ]

    assert activity(zone, {:challenge, guid, :abandon, @hear_ye, 1}) == :ok

    assert shortcuts(collect_packets_for(1_000)) == [
             %{spell: @vigilant_bell, reason: 4, source: @hear_ye, add: false}
           ]
  end

  test "no reported Ability challenge sends its spell under a path mission's reason", %{
    zone: zone
  } do
    guid = join(zone)
    _ = Instance.info(zone)
    collect_packets(300)

    for {id, spell} <- [{182, 28_780}, {286, 31_138}, {154, 26_731}, {1003, 55_701}] do
      assert activity(zone, {:challenge, guid, :unlock, id, 1}) == :ok
      assert activity(zone, {:challenge, guid, :activate, id, 1}) == :ok
      assert activity(zone, {:challenge, guid, :abandon, id, 1}) == :ok

      sent = shortcuts(collect_packets_for(500))

      # Reason 0 is the one the client's map and path add-ons raise errors on.
      refute Enum.any?(sent, &(&1.reason == 0)), "challenge #{id} sent reason 0: #{inspect(sent)}"

      assert sent == [
               %{spell: spell, reason: 4, source: id, add: true},
               %{spell: spell, reason: 4, source: id, add: false}
             ]
    end
  end

  test "the reported Ability challenges hand over their spell, and a Combat one none" do
    for {id, spell} <- [
          {182, 28_780},
          {286, 31_138},
          {154, 26_731},
          {1003, 55_701},
          {@hear_ye, @vigilant_bell}
        ] do
      assert Challenge.ability_spell(id) == spell, "challenge #{id}"
    end

    # Savannah Slayer
    assert Challenge.ability_spell(18) == nil
  end

  test "casting the Vigilant Bell beside a commoner counts, and ends with the challenge" do
    zone = start_zone(scripts: [{:map, :all, __MODULE__.Commoner, nil}])
    guid = join(zone)
    assert eventually(fn -> creatures_of(zone, 31_431, {0.0, 0.0, 0.0}) != [] end, 3_000)
    _ = Instance.info(zone)
    assert activity(zone, {:challenge, guid, :activate, @hear_ye, 1}) == :ok
    collect_packets(300)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @vigilant_bell,
      target_id: 0,
      client_cast_id: 7
    })

    assert eventually(fn -> count(zone, guid) == 1 end, 3_000),
           "casting the Vigilant Bell did not count"

    assert activity(zone, {:challenge, guid, :abandon, @hear_ye, 1}) == :ok
  end

  test "the bell is not cast for a challenge that is not running", %{zone: zone} do
    guid = join(zone)
    _ = Instance.info(zone)
    collect_packets(300)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @vigilant_bell,
      target_id: 0,
      client_cast_id: 7
    })

    assert collect_packets_for(1_000) == [], "the bell was cast with no challenge running"
    assert count(zone, guid) == nil
  end
end
