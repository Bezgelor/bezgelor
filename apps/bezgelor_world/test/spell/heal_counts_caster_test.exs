defmodule BezgelorWorld.Spell.HealCountsCasterTest do
  @moduledoc """
  Heals "to yourself or an ally" count their caster among the units they choose from (Spell4TargetMechanics
  flag 0x20, `BezgelorWorld.Spell.AoeTargets.counts_caster/2`). They have rows for telegraph targets only, so a
  Medic alone was not healed by Triage (GitHub #2777), nor an Esper by Mending Banner (#1125), nor one standing in
  their Warden's circle (#1126).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Spell.{AoeTargets, Caster, PlayerProperties, Vital}

  @triage 29_888
  @runic_healing 38_507
  @mending_banner 33_345
  @warden 33_392
  @warden_heal 36_660
  @dual_fire 39_068
  # "Restore health and Pull party members": no flag 0x20.
  @extricate 42_241

  @caster 0x2000_0001
  @ally 0x2000_0002
  @pos {100.0, 0.0, 100.0}

  defp player(guid, class, position, health) do
    vitals =
      for v <- Enum.to_list(5..11) ++ [15, 18, 19],
          {:ok, c} <- [Vital.canonical(v, class)],
          into: %{},
          do: {c, 1_000.0}

    # An Esper holds 5 Psi Points at most, and Mending Banner heals by the number spent.
    vitals = if class == 3, do: Map.put(vitals, 6, 5.0), else: vitals

    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 50,
      health: health,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 50) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
      alive?: true,
      class: class,
      vitals: vitals,
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2, distance)

  # The units healed by one cast of `spell4_id` by the first of `units`, with the casts it proxies.
  defp healed(spell4_id, units, moved_to \\ nil) do
    for {:heal, guid, n} when n > 0 <- cast(spell4_id, units, moved_to), uniq: true, do: guid
  end

  # Every action of the cast and those it proxies; the caster walks to `moved_to` once the press has gone off.
  defp cast(spell4_id, [caster | _] = units, moved_to) do
    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end,
      # All of one party: Extricate is for party members.
      same_group?: fn _one, _other -> true end
    }

    {state, actions} =
      Caster.cast(Caster.new(), %{spell4_id: spell4_id, user_initiated: false}, caster, 0)

    later = if moved_to, do: %{caster | position: moved_to}, else: caster
    [{:schedule, ms, id}] = for {:schedule, _, _} = s <- actions, do: s
    {state, more} = Caster.execute(state, id, caster, ms, world)
    actions ++ more ++ follow(state, more, later, world, ms, 40)
  end

  defp follow(_state, [], _caster, _world, _now, _left), do: []

  defp follow(state, [{:schedule, ms, id} | rest], caster, world, now, left) when left > 0 do
    {state, more} = Caster.execute(state, id, caster, now + ms, world)

    more ++
      follow(
        state,
        rest ++ for({:schedule, _, _} = s <- more, do: s),
        caster,
        world,
        now + ms,
        left - 1
      )
  end

  # A cast made a little later (the one at a field unit placed at the line's end).
  defp follow(state, [{:delayed_cast, ms, request} | rest], caster, world, now, left)
       when left > 0 do
    {state, more} = Caster.cast(state, request, caster, now + ms)
    more ++ follow(state, more ++ rest, caster, world, now + ms, left - 1)
  end

  # What lands later, after its missile, its swing or its row's own delay. A player's heal is settled only then, as the
  # zone does it (`Zone.Instance` `{:spell_impact, ...}`).
  defp follow(state, [{:impact, ms, _guid, landed, _blocked} | rest], caster, world, now, left) do
    settled =
      Enum.flat_map(landed, fn
        {:resolve_health_heal, guid, heal} ->
          Caster.resolve_health_heal(world.unit.(guid), heal, now + ms)

        action ->
          [action]
      end)

    settled ++ follow(state, settled ++ rest, caster, world, now, left)
  end

  defp follow(state, [_ | rest], caster, world, now, left),
    do: follow(state, rest, caster, world, now, left)

  test "Triage heals the Medic when no ally is in its area" do
    assert healed(@triage, [player(@caster, 4, @pos, 50_000)]) == [@caster]
  end

  test "Triage heals one unit: whoever is missing the most health, the Medic or the ally" do
    medic = &player(@caster, 4, @pos, &1)
    ally = &player(@ally, 4, ahead(10.0), &1)

    assert healed(@triage, [medic.(90_000), ally.(50_000)]) == [@ally]
    assert healed(@triage, [medic.(50_000), ally.(90_000)]) == [@caster]
  end

  test "a caster who is not hurt never takes a hurt ally's place" do
    assert healed(@triage, [
             player(@caster, 4, @pos, 100_000),
             player(@ally, 4, ahead(10.0), 99_000)
           ]) == [@ally]

    assert healed(@mending_banner, [
             player(@caster, 3, @pos, 100_000),
             player(@ally, 3, ahead(10.0), 99_000)
           ]) == [@ally]
  end

  test "Dual Fire heals 5: the most hurt, the Spellslinger among them only when more hurt than an ally" do
    allies = for n <- 1..5, do: player(@ally + n, 7, ahead(6.0 + n), 90_000 - n * 1_000)
    guids = Enum.map(allies, & &1.guid)

    assert Enum.sort(healed(@dual_fire, [player(@caster, 7, @pos, 100_000) | allies])) == guids

    # The least hurt of the five gives way to a Spellslinger at half health.
    assert Enum.sort(healed(@dual_fire, [player(@caster, 7, @pos, 50_000) | allies])) ==
             Enum.sort([@caster | tl(guids)])
  end

  for {name, spell4_id, class} <- [
        {"Triage", 29_888, 4},
        {"Mending Banner (#1125)", 33_345, 3},
        {"Warden, its heal (#1126)", 36_660, 3},
        {"Runic Healing", 38_507, 7},
        {"Runic Healing, Spell Surge", 52_707, 7},
        {"Regenerative Pulse", 39_646, 7},
        {"Regenerative Pulse, Spell Surge", 47_080, 7},
        {"Dual Fire", 39_068, 7},
        {"Dual Fire, Spell Surge", 53_286, 7}
      ] do
    test "#{name} heals its caster when alone" do
      assert healed(unquote(spell4_id), [player(@caster, unquote(class), @pos, 50_000)]) == [
               @caster
             ]
    end
  end

  # "Conjure a Warden at the location of the most injured ally": the press's mechanic (66, flags 0x89) has no
  # flag 0x20, so it needs an ally; the Warden's own circle then heals the Esper who stands in it.
  test "Warden is placed at an ally, and heals the Esper inside its circle" do
    esper = player(@caster, 3, @pos, 50_000)

    assert Enum.sort(healed(@warden, [esper, player(@ally, 3, ahead(10.0), 60_000)])) == [
             @caster,
             @ally
           ]

    # 14.5 m away, out of the Warden's 12 m.
    assert healed(@warden, [esper, player(@ally, 3, ahead(14.5), 60_000)]) == [@ally]

    at_ally = cast(@warden, [esper, player(@ally, 3, ahead(10.0), 60_000)], nil)
    refute Enum.any?(at_ally, &match?({:spawn_field_unit, _}, &1))
  end

  # "It is now a line target and will attach a Warden to the end of the line or the ally with the most missing
  # health" (patch notes, 2016-08-15).
  test "with no ally in its line the Warden stands at the line's end, and heals an Esper who walks to it" do
    esper = player(@caster, 3, @pos, 50_000)

    assert [%{position: point}] =
             for({:spawn_field_unit, field} <- cast(@warden, [esper], nil), do: field)

    assert_in_delta Telegraph.distance(point, ahead(15.0)), 0.0, 0.1
    assert healed(@warden, [esper]) == []
    assert healed(@warden, [esper], ahead(10.0)) == [@caster]
  end

  test "which spells count their caster, and where it has to stand" do
    player = player(@caster, 4, @pos, 50_000)
    counts = fn id -> id |> spell4() |> AoeTargets.counts_caster(player) end

    assert counts.(@triage) == :always
    assert counts.(@runic_healing) == :always
    assert counts.(@mending_banner) == :always
    # The Warden's own circle: the Esper has to stand in it.
    assert counts.(@warden_heal) == :inside
    assert counts.(@warden) == false
    assert counts.(@extricate) == false
    # Crisis Wave, "yourself and 4 allies": the caster has a row of its own.
    assert counts.(41_382) == false
    # Atomic Surge, for foes.
    assert counts.(32_351) == false
    assert AoeTargets.counts_caster(spell4(@triage), %{player | type: :creature}) == false
  end

  test "no spell with a row that harms telegraph targets, or a mechanic for foes, counts its caster" do
    player = player(@caster, 4, @pos, 50_000)

    counting =
      for spell4 <- BezgelorData.Store.list(:spells),
          AoeTargets.counts_caster(spell4, player) != false,
          do: spell4

    assert length(counting) > 200

    # The areas for their caster alone, which take no foe whatever their mechanic: the Esper's Locus of Power and its
    # collapse (`@caster_areas`, GitHub #2911), and no other.
    own = Enum.filter(counting, &(AoeTargets.disposition(&1) == :caster))
    assert own |> Enum.map(& &1.base_spell_id) |> Enum.uniq() |> Enum.sort() == [63_010, 63_239]

    for %{id: id, base_spell_id: base} = spell4 <- counting do
      {:ok, %{spell4TargetMechanicId: mechanic}} = BezgelorData.Store.get_spell4_base(base)
      {:ok, %{flags: flags}} = BezgelorData.Store.get(:spell4_target_mechanics, mechanic)

      if spell4 in own,
        do: assert(Bitwise.band(flags, 0x20) != 0, "spell #{id}"),
        else: assert(Bitwise.band(flags, 0x38) == 0x28, "spell #{id}")

      # Damage, DistanceDependentDamage, Transference.
      refute Enum.any?(BezgelorData.Store.get_spell4_effects(id), fn row ->
               Map.get(row, :effectType) in [0x08, 0x0C, 0x05] and
                 Bitwise.band(Map.get(row, :targetFlags, 0), 4) != 0
             end),
             "spell #{id}"
    end
  end

  test "Epiphany's three seeds go to the allies it heals, and the Esper gets one only when one is left" do
    esper = player(@caster, 3, @pos, 50_000)
    allies = for n <- 1..3, do: player(@ally + n, 3, ahead(1.5 + n / 2), 50_000)

    seeded = fn units ->
      for {:delayed_cast, _, %{spell4_id: 88_292} = request} <- cast(88_086, units, nil),
          do: Map.get(request, :target_id, @caster)
    end

    assert Enum.sort(seeded.([esper | allies])) == for(a <- allies, do: a.guid)
    assert Enum.sort(seeded.([esper, hd(allies)])) == [@caster, @ally + 1]
    assert seeded.([esper]) == [@caster]
  end

  # Its heal lands 500 ms after the cast went off: that it is found when it heals an ally is what makes the empty list
  # of the Medic alone say something.
  test "Extricate heals the ally in its line, not the Medic" do
    medic = player(@caster, 4, @pos, 50_000)
    assert healed(@extricate, [medic, player(@ally, 4, ahead(10.0), 50_000)]) == [@ally]
    assert healed(@extricate, [medic]) == []
  end

  defp spell4(id) do
    {:ok, spell4} = BezgelorData.Store.get(:spells, id)
    spell4
  end
end
