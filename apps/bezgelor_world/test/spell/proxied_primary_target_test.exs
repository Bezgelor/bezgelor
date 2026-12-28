defmodule BezgelorWorld.Spell.ProxiedPrimaryTargetTest do
  @moduledoc """
  A cast the server makes at a unit other than the caster names that unit as its primary target
  (ServerSpellStart's PrimaryTargetId), so the client draws the spell's primary-target missile
  to it (bez-njow, Mending Probes).

  Mending Probes (41333) has one Proxy row of its HoT 41334, aimed at the caster (0x1) and the
  telegraph targets (0x4). The HoT's missile is Spell4ClientMissile 5333, a revolver
  (`missileType` 3) with `originUnitEnum` 0 and `targetFlags` 0x2: the client sends it from the
  caster to the spell's primary target (WildStar64.exe 0x140546060 -> 0x1405458e0 -> 0x140545760).
  The server named the caster as the primary target of every one of those casts, so every probe
  flew from the Medic to the Medic. docs/research/2026-10-23-mending-probes.md.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Vital}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @mending_probes 41_333
  @probes_hot 41_334
  @pos {100.0, 0.0, 100.0}
  @exile 167
  @medic_class 4

  @target_primary 0x02
  @target_telegraph 0x04

  defp player(guid, position) do
    vitals =
      for v <- [15, 18],
          {:ok, c} <- [Vital.canonical(v, @medic_class)],
          into: %{},
          do: {c, 1_000.0}

    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: @exile,
      level: 15,
      health: 1_000,
      max_health: 1_000,
      shield: 0,
      max_shield: 0,
      properties:
        PlayerProperties.base(@medic_class, 15) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
      alive?: true,
      class: @medic_class,
      vitals: vitals,
      abilities: [],
      action_set: [],
      auras: [],
      aura_casters: []
    }
  end

  defp at(distance, degrees),
    do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2 + degrees * :math.pi() / 180, distance)

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        lo, hi when hi <= 103 -> div(lo + hi, 2)
        _lo, hi -> hi
      end
    }
  end

  # A press of the quest tracker's ability `spell4_id` at `target` (nil: at nobody) with and without the mark the zone gives such a
  # press (`objective_ability`): `{primary target named, everything the cast did but its packets}` of each.
  defp ability_press(spell4_id, player, units, target) do
    for mark <- [%{objective_ability: true}, %{}] do
      world = world([player | units])
      request = Map.merge(%{spell4_id: spell4_id, client_cast_id: 7, target_id: target || 0}, mark)
      {state, actions} = Caster.cast(Caster.new(), request, player, 1_000)
      cast_id = hd(for {:schedule, _, id} <- actions, do: id)
      {_state, executed} = Caster.execute(state, cast_id, player, 1_000, world)
      [start | _] = for {:start, start} <- decode(actions), do: start
      went = for {:go, go} <- decode(executed), do: Enum.map(go.targets, &{&1.unit_id, &1.flags})
      did = for a <- executed, not match?({_to, op, bin} when is_atom(op) and is_binary(bin), a), do: elem(a, 0)
      {start.primary_target_id, {went, did}}
    end
  end

  # The InitialPositions of the start and of the Go of such a press: `[{unit, flags, position}]` of each.
  defp ability_positions(spell4_id, player, target) do
    world = world([player, target])
    request = %{spell4_id: spell4_id, client_cast_id: 7, target_id: target.guid, objective_ability: true}
    {state, actions} = Caster.cast(Caster.new(), request, player, 1_000)
    cast_id = hd(for {:schedule, _, id} <- actions, do: id)
    {_state, executed} = Caster.execute(state, cast_id, player, 1_000, world)
    [start | _] = for {:start, start} <- decode(actions), do: start
    [go | _] = for {:go, go} <- decode(executed), do: go
    for packet <- [start, go], do: Enum.map(packet.initial_positions, &{&1.unit_id, &1.flags, &1.position})
  end

  defp assert_near({x, y, z}, {a, b, c}) do
    for {p, q} <- [{x, a}, {y, b}, {z, c}], do: assert_in_delta(p, q, 0.01)
  end

  defp canister(guid, position) do
    guid
    |> player(position)
    |> Map.merge(%{type: :creature, entity_type: 10, creature_id: 38_434, faction: 691, level: 38})
  end

  describe "a quest ability pressed at a unit (ClientCastObjectiveAbility)" do
    # Lopp Grenade ("Soulrot Survivor" 7907): one unit (target mechanic 3), a missile to the primary target.
    test "names the unit, and changes nothing about whom it hits and what it does" do
      player = player(0x2000_0001, @pos)
      canister = canister(0x4000_0007, at(8.0, 0.0))
      assert [{named, result}, {unmarked, result}] = ability_press(69_084, player, [canister], canister.guid)
      assert named == canister.guid
      assert unmarked == player.guid
      assert {[[{hit, _}]], did} = result
      assert hit == canister.guid
      assert :despawn_unit in did
    end

    # The Sticky Grenade of a path mission: the client draws a 5 m circle on the target, where the server says it stands.
    test "places the unit where it stands, so a circle on the target is drawn there and not round the player" do
      player = player(0x2000_0001, @pos)
      target = canister(0x4000_0007, at(8.0, 0.0))
      assert [start, go] = ability_positions(29_855, player, target)
      # (the press does not say where the unit stands: the start names the player as the caster alone)
      assert [{guid, 0x1, _}] = start
      assert guid == player.guid
      assert [{^guid, 0x1, _}, {unit, 0x2, position}] = go
      assert unit == target.guid
      assert_near(position, target.position)
    end

    test "one for the player alone, or for a point on the ground, names the player as before" do
      player = player(0x2000_0001, @pos)
      canister = canister(0x4000_0007, at(5.0, 0.0))

      # "Q7023 Dig" (target mechanic: self) and "Migisi's Stinkbomb" (a point), pressed with a unit selected.
      for spell <- [38_040, 30_832] do
        assert [{named, result}, {named, result}] = ability_press(spell, player, [canister], canister.guid)
        assert named == player.guid
      end
    end
  end

  # The medic presses `spell4_id` (naming `target`) among `units`, and every cast it proxies runs.
  # Returns `%{press: packets, children: [packets per proxied cast]}`; packets are
  # `{:start | :go, decoded}` in order.
  defp press(spell4_id, medic, units, target \\ nil) do
    world = world([medic | units])
    request = %{spell4_id: spell4_id, client_cast_id: 7, target_id: target || medic.guid}
    {state, actions} = Caster.cast(Caster.new(), request, medic, 1_000)
    cast_id = hd(for {:schedule, _, id} <- actions, do: id)
    {state, executed} = Caster.execute(state, cast_id, medic, 1_000, world)

    children =
      for {:schedule, ms, id} <- executed do
        {_state, run} = Caster.execute(state, id, medic, 1_000 + ms, world)
        decode(run)
      end

    %{start: decode(actions), press: decode(executed), children: children}
  end

  defp decode(actions) do
    for action <- actions, packet = packet(action), do: packet
  end

  defp packet({_to, :server_spell_start, bin}), do: {:start, Decode.start(bin)}
  defp packet({_to, :server_spell_confirm_cast, bin}), do: {:start, Decode.confirm(bin)}
  defp packet({_to, :server_spell_go, bin}), do: {:go, Decode.go(bin)}
  defp packet(_), do: nil

  # The proxied HoT casts as `{primary target, [{unit, flags}] of its Go}`.
  defp hot_casts(%{press: press, children: children}) do
    starts = for {:start, %{spell4_id: @probes_hot} = s} <- press, do: s

    # A proxied cast's ServerSpellStart goes out with the execution that proxies it; its own
    # execution (a child run) sends the Go.
    for {start, child} <- Enum.zip(starts, children) do
      [go] = for {:go, go} <- child, do: go
      assert go.server_unique_id == start.server_unique_id
      {start.primary_target_id, Enum.map(go.targets, &{&1.unit_id, &1.flags})}
    end
  end

  describe "the data the client's missile rule works from" do
    test "Mending Probes' HoT draws a revolver missile that goes caster -> primary target" do
      assert [%{effectType: 0x1A, targetFlags: 5, dataBits00: @probes_hot}] =
               Store.get_spell4_effects(@mending_probes)

      assert {:ok, %{spell4ClientMissileId00: 5333}} = Store.get(:spell4_missiles, @probes_hot)

      # missileType 3 (revolver), targetFlags 0x2 (the primary target), originUnitEnum 0 (the
      # caster; sparse tables leave a 0 out) and castStage 0 (drawn at ServerSpellGo).
      assert {:ok, missile} = Store.get(:spell4_client_missiles, 5333)
      assert missile.missileType == 3
      assert missile.targetFlags == 2
      assert Map.get(missile, :originUnitEnum, 0) == 0
      assert Map.get(missile, :castStage, 0) == 0

      # The cast itself draws none: the probes are the HoT's.
      assert Store.get(:spell4_missiles, @mending_probes) == :error
    end
  end

  describe "Mending Probes (41333) with the medic and two allies" do
    setup do
      medic = player(0x2000_0001, @pos)

      allies =
        for {d, n} <- Enum.with_index([2.0, 3.0], 1), do: player(0x2000_0010 + n, at(d, 60.0 * n))

      %{medic: medic, allies: allies, result: press(@mending_probes, medic, allies)}
    end

    test "the press itself names the medic (its own cast, no missile)", %{
      medic: medic,
      result: result
    } do
      assert [{:start, %{spell4_id: @mending_probes, primary_target_id: primary}}] = result.start
      assert primary == medic.guid
    end

    test "one HoT cast per healed unit, five units in all counting the medic", %{
      medic: medic,
      allies: allies,
      result: result
    } do
      casts = hot_casts(result)
      assert length(casts) == 1 + length(allies)

      assert Enum.sort(Enum.map(casts, fn {_primary, [{unit, _}]} -> unit end)) ==
               Enum.sort([medic.guid | Enum.map(allies, & &1.guid)])
    end

    test "each ally's HoT cast names that ally as its primary target, and lists it as such", %{
      medic: medic,
      allies: allies,
      result: result
    } do
      casts = hot_casts(result)

      for ally <- allies do
        assert {ally.guid, [{ally.guid, @target_primary + @target_telegraph}]} in casts
      end

      # The medic's own probe: the caster is the primary target (the probe circles the medic).
      assert Enum.any?(casts, fn {primary, [{unit, _}]} ->
               primary == medic.guid and unit == medic.guid
             end)
    end

    test "no ally's cast names the medic as primary target (the probe would fly medic -> medic)",
         %{
           medic: medic,
           allies: allies,
           result: result
         } do
      for {primary, [{unit, _flags}]} <- hot_casts(result), unit in Enum.map(allies, & &1.guid) do
        refute primary == medic.guid
      end
    end
  end

  describe "the rule is general" do
    test "a pressed spell on an ally still names the caster (NexusForever, player casts)" do
      medic = player(0x2000_0001, @pos)
      ally = player(0x2000_0011, at(3.0, 0.0))
      # Healing Touch-like single-target press: any spell, the rule is about who made the cast.
      request = %{spell4_id: @probes_hot, client_cast_id: 7, target_id: ally.guid}
      {_state, actions} = Caster.cast(Caster.new(), request, medic, 1_000)
      [{:start, start}] = decode(actions)
      assert start.primary_target_id == medic.guid
    end

    test "a server-made cast without a target, or at the caster, names the caster" do
      medic = player(0x2000_0001, @pos)

      for request <- [
            %{spell4_id: @probes_hot, user_initiated: false},
            %{spell4_id: @probes_hot, user_initiated: false, target_id: medic.guid}
          ] do
        {_state, actions} = Caster.cast(Caster.new(), request, medic, 1_000)
        [{:start, start}] = decode(actions)
        assert start.primary_target_id == medic.guid
      end
    end

    test "a server-made cast at another unit names that unit (any proxy or periodic proxy)" do
      medic = player(0x2000_0001, @pos)
      ally = player(0x2000_0011, at(3.0, 0.0))
      request = %{spell4_id: @probes_hot, user_initiated: false, target_id: ally.guid}
      {_state, actions} = Caster.cast(Caster.new(), request, medic, 1_000)
      [{:start, start}] = decode(actions)
      assert start.primary_target_id == ally.guid
    end
  end
end
