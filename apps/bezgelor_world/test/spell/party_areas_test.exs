defmodule BezgelorWorld.Spell.PartyAreasTest do
  @moduledoc """
  Areas for "party members" take the caster's party and nobody else: `Spell.AoeTargets.for_party?/1` reads them from
  the client's Spell4Base (`spell4ValidTargetId` 3 or 18). Protection Probes, Volatile Injection, Reverie and
  Bloodthirst took any ally near, as did Void Pact, Sentinel, Extricate's heal and Emergency Reserves from Tier 4.

  The world here says who is of one party; that a zone says so by the group, or by the team in a match, is
  `Combat.MatchPartyTest`'s.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AoeTargets, Caster, PlayerProperties}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @caster 0x2000_0001
  @mate 0x2000_0002
  @stranger 0x2000_0003
  @bot 0x4000_0001
  @pet 0x4000_0002
  @names %{@mate => :mate, @stranger => :stranger, @bot => :bot, @pet => :pet}
  @pos {100.0, 0.0, 100.0}

  # {name, class, Spell4Base of the area, its tier indexes}. Reverie has one spell for each number of Psi Points spent.
  @areas [
    {"Protection Probes", 4, 25_613, 1..9},
    {"Volatile Injection", 2, 25_951, 1..9},
    {"Bloodthirst", 5, 23_829, 1..9},
    {"Reverie, 1 Psi Point", 3, 19_220, 1..9},
    {"Reverie, 2 Psi Points", 3, 19_221, 1..9},
    {"Reverie, 3 Psi Points", 3, 19_222, 1..9},
    {"Reverie, 4 Psi Points", 3, 19_223, 1..9},
    {"Reverie, 5 Psi Points", 3, 19_224, 1..9},
    {"Empowering Probes", 4, 25_729, 1..9},
    {"Void Pact", 7, 34_372, 1..9},
    {"Extricate", 4, 26_433, 1..9},
    {"Sentinel", 1, 35_501, 1..9},
    # Tier 4 and up: "Grant Emergency Reserves to 4 party members" (text 518120).
    {"Emergency Reserves", 1, 18_585, 5..9},
    # "Only affects the caster and their group mates" (text 501097).
    {"Explorer's Safe Fall", 1, 37_303, 1..3},
    # "Use this to take you and your group to a safe area" (text 566051). The PvP form: its row asks for the PvP flag or
    # zone 140 (prerequisite 29136), where the caster below is. The other form's (46796, 29135) asks for the flag and
    # not that zone, and the server has no rule for the flag (type 217), so that row reaches nobody yet.
    {"Bail Out", 1, 46_798, 1..3}
  ]

  for {name, class, base, tiers} <- @areas do
    test "#{name} takes the party member at every tier, not the stranger, the friendly bot nor the caster's pet" do
      for tier <- unquote(Macro.escape(tiers)) do
        id = spell4_id(unquote(base), tier)
        names = for guid <- taken(id, unquote(class), [@mate]), do: Map.fetch!(@names, guid)
        assert {id, tier, names} == {id, tier, [:mate]}
      end
    end

    # What the test above rests on: the stranger stands in the area and is one it could take.
    test "#{name} takes the same stranger once they are in the party" do
      assert @stranger in taken(spell4_id(unquote(base), unquote(tiers.first)), unquote(class), [@mate, @stranger])
    end
  end

  # One place, for the party member who misses the most health: a stranger who misses more does not use it up.
  test "Sentinel's one place goes to the party member, however badly hurt the stranger is" do
    sentinel = spell4_id(35_501, 1)
    assert %{targetCount: 1, targetSelection: 5} = Store.spell4_aoe_target_constraints(sentinel)
    assert taken(sentinel, 1, [@mate]) == [@mate]
    assert taken(sentinel, 1, [@mate, @stranger]) == [@stranger]
    assert taken(sentinel, 1, []) == []
  end

  test "control: an area for allies (Mending Probes) takes the stranger, the bot and the pet too" do
    assert Enum.sort(taken(41_333, 4, [@mate])) == Enum.sort([@mate, @stranger, @bot, @pet])
  end

  describe "for_party?/1" do
    test "the areas whose text says so: also Power Link, Transfusion, Safe Fall and Bail Out" do
      bases = for({_, _, base, _} <- @areas, do: base) ++ [55_436, 55_439, 53_688, 46_796]
      for base <- bases, do: assert(AoeTargets.for_party?(%{base_spell_id: base}), "Spell4Base #{base}")
    end

    test "Power Link's bit is one of three in its mask, the others' stands alone" do
      assert {:ok, %{spell4ValidTargetId: 18}} = Store.get_spell4_base(55_436)
      assert {:ok, %{spell4ValidTargetId: 3}} = Store.get_spell4_base(25_613)
    end

    test "not Defense Grid's field, which has the bit: left alone by choice, its text says allies" do
      assert {:ok, %{spell4ValidTargetId: 3}} = Store.get_spell4_base(35_526)
      refute AoeTargets.for_party?(%{base_spell_id: 35_526})
    end

    test "not the areas for allies, nor those that say \"party member\" without the bit" do
      # Mending Probes, Crisis Wave, Mental Boon, Cellular Regeneration, Mirage, Rejuvenator.
      for base <- [25_530, 25_579, 22_085, 39_226, 19_362, 24_867],
          do: refute(AoeTargets.for_party?(%{base_spell_id: base}), "Spell4Base #{base}")

      refute AoeTargets.for_party?(%{base_spell_id: 0})
      refute AoeTargets.for_party?(%{id: 1})
    end
  end

  defp spell4_id(base, tier) do
    {:ok, %{id: id}} = Store.get_spell4_for_tier(base, tier)
    id
  end

  # Whom else than its caster one cast of the area takes, as its ServerSpellGo names them. All stand in a line before
  # the caster (Extricate's area is a lane): the caster's pet and the bot nearest, then the stranger, who is hurt worst,
  # then the mate.
  defp taken(spell4_id, class, party) do
    caster = unit(@caster, :player, class, @pos, 50_000) |> Map.put(:world_zone_id, 140)

    units = [
      caster,
      unit(@pet, :creature, nil, ahead(2.0), 60_000) |> Map.put(:owner_guid, @caster),
      unit(@bot, :creature, nil, ahead(3.0), 60_000),
      unit(@stranger, :player, 1, ahead(5.0), 20_000),
      unit(@mate, :player, 1, ahead(8.0), 40_000)
    ]

    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end,
      same_group?: fn @caster, other -> other in party end
    }

    request = %{spell4_id: spell4_id, user_initiated: false}
    {state, actions} = Caster.cast(Caster.new(), request, caster, 0)
    [{ms, cast_id} | _] = for {:schedule, ms, id} <- actions, do: {ms, id}
    {_state, actions} = Caster.execute(state, cast_id, caster, ms, world)

    for {_, :server_spell_go, data} <- actions, guid <- Decode.go(data).target_ids, guid != @caster, uniq: true, do: guid
  end

  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2, distance)

  defp unit(guid, type, class, position, health) do
    %{
      guid: guid,
      type: type,
      entity_type: if(type == :player, do: 20, else: 0),
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: health,
      max_health: 100_000,
      shield: 0,
      max_shield: 10_000,
      properties: PlayerProperties.base(class || 1, 50) |> Map.put(35, 1_000.0) |> Map.put(36, 1_000.0),
      alive?: true,
      class: class,
      race: 1,
      sex: 0,
      # Enough of everything a cast costs.
      vitals: Map.new(1..20, &{&1, 1_000.0}),
      abilities: [],
      action_set: [],
      auras: [],
      aura_casters: []
    }
  end
end
