defmodule BezgelorWorld.Combat.HealToShieldConversionTest do
  @moduledoc """
  UnitProperty2 111 HealToShieldConversion, carried by the Warrior's Reserve Power (AMP 61, augment 59165, row 141838;
  its rule is text 530923): a fifth of each heal goes to the shield, and what the shield cannot take is health again.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{Caster, PropertyModifiers}
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @conversion 111
  @reserve_power_amp 61
  @reserve_power 59_165
  @reserve_power_row 141_838

  @heal %{id: 10, effectType: 10, targetFlags: 2, dataBits00: 0x3F80_0000, dataBits01: 100}
  @shield %{@heal | id: 118, effectType: 118}
  @spell %{id: 200_000}

  test "the AMP's row adds 0.2 to the conversion" do
    assert {:ok, %{spell4IdAugment: @reserve_power}} = Amps.get(@reserve_power_amp)
    assert {:ok, row} = Store.get(:spell4_effects, @reserve_power_row)
    assert %{property: @conversion, flat: flat} = PropertyModifiers.from_effect(row)
    assert_in_delta flat, 0.2, 1.0e-6
  end

  describe "a heal of 100" do
    test "gives 20 to the shield instead of health, and the same threat" do
      actions = heal(target(shield: 0))

      assert restored(actions) == {80, 20}
      assert shield_logs(actions) == [{12, 20, 0}]
      assert threat(actions) == 100
    end

    test "gives what the shield has no room for back to health" do
      assert restored(heal(target(shield: 995))) == {95, 5}

      full = heal(target(shield: 1_000))
      assert restored(full) == {100, 0}
      assert shield_logs(full) == []
    end

    test "still fills the shield of a target at full health" do
      assert {[%{damage: %{adjusted_damage: 0, overkill_amount: 80}}], actions} =
               run([@heal], target(shield: 0, health: 10_000))

      assert restored(actions) == {0, 20}
    end

    test "is all health without the property, and on a creature" do
      for target <- [
            put_in(target(shield: 0).properties[@conversion], 0.0),
            %{target(shield: 0) | properties: %{}},
            %{target(shield: 0) | type: :creature}
          ] do
        actions = heal(target)
        assert restored(actions) == {100, 0}
        assert shield_logs(actions) == []
        assert threat(actions) == 100
      end
    end

    test "converts its Multi-Heal too, into the room the first part left" do
      healer = put_in(healer().properties, %{102 => 0.0, 112 => 0.5, 154 => 1.0})
      {_, actions} = run([@heal], target(shield: 975), healer)

      # 100 -> 80 and 20; 50 -> 10 to a shield with room for 5, so 45 and 5.
      assert for({:heal, 2, amount} <- actions, do: amount) == [80, 45]
      assert for({:heal_shield, 2, amount} <- actions, do: amount) == [20, 5]
      assert shield_logs(actions) == [{12, 20, 0}, {13, 5, 0}]
    end

    test "counts the shield restored earlier in the same cast" do
      {_, twice} = run([@heal, @heal], target(shield: 975))
      assert restored(twice) == {175, 25}

      {_, after_shield_heal} = run([@shield, @heal], target(shield: 890))
      assert for({:heal_shield, 2, amount} <- after_shield_heal, do: amount) == [100, 10]
      assert for({:heal, 2, amount} <- after_shield_heal, do: amount) == [90]
    end

    test "over time converts each tick" do
      tick = %{
        effect_unique_id: 1,
        periodic: %{
          kind: :heal,
          effect: Map.put(@heal, :tickTime, 1_000),
          spell4: @spell,
          caster: healer()
        }
      }

      assert restored(Caster.periodic_tick(tick, target(shield: 0), random: &fixed/2)) == {80, 20}
    end
  end

  test "a shield heal is not converted" do
    {_, actions} = run([@shield], target(shield: 0))
    assert restored(actions) == {0, 100}
  end

  describe "in a zone" do
    @warrior_id 6_111
    @healer_ids [6_112, 6_113, 6_114]
    @mind_over_body 19_030
    # Its heal lands with a missile, after the cast.
    @healing_torrent 39_116
    @position {1_000.0, 10.0, 1_000.0}
    @yaw 1.5

    setup do
      packet_log()
      {zone, _world} = start_zone()

      warrior =
        enter_player(zone, @warrior_id,
          class: 1,
          level: 50,
          health: 10_000,
          position: ahead(@position, @yaw, 20.0)
        )

      assert %{max_health: 10_000} = player(zone, warrior)

      %{zone: zone, warrior: warrior}
    end

    for {name, class, spell} <- [
          {"Mind Over Body", 3, @mind_over_body},
          {"Healing Torrent, on impact,", 7, {:spell4, @healing_torrent}}
        ] do
      test "#{name} heals health alone without Reserve Power, and a fifth goes to the shield with it",
           ctx do
        spell = unquote(Macro.escape(spell))
        # A healer for each cast, so that no cooldown is in the way.
        [first, second, third] =
          for id <- @healer_ids, do: enter_healer(ctx.zone, id, unquote(class))

        assert {_health, 0} = land(ctx, first, spell, 100_000)

        put_on_reserve_power(ctx)
        assert {health, shield} = land(ctx, second, spell, 100_000)
        assert_in_delta shield / (health + shield), 0.2, 0.02

        # Room for 3: the rest of the fifth is health again.
        assert {capped_health, 3} = land(ctx, third, spell, 1_003)
        # (a heal rolls 95 to 102 %)
        assert_in_delta capped_health + 3, health + shield, (health + shield) * 0.09
      end
    end

    # A healer whose heals neither crit nor Multi-Heal, with the Support Power (36) to tell them from the
    # warrior's own regeneration (50 a tick).
    defp enter_healer(zone, id, class) do
      healer = enter_player(zone, id, class: class, level: 50, position: @position, yaw: @yaw)

      :ok =
        Instance.update_entity(zone, healer, fn entity ->
          Map.put(entity, :properties, %{29 => 0.0, 36 => 20_000.0, 102 => 0.0, 154 => 0.0})
        end)

      healer
    end

    defp put_on_reserve_power(ctx) do
      send(server(ctx), {:spec_auras, ctx.warrior, [], [@reserve_power]})

      eventually(fn ->
        auras = Map.get(zone_state(ctx.zone).player_info[ctx.warrior], :auras) || %{}
        Enum.any?(auras, fn {_, aura} -> aura.effect_id == @reserve_power_row end)
      end)
    end

    # One cast on the warrior, at a tenth of its health and 1000 shield of `max`: what health and shield gained.
    defp land(ctx, healer, spell, max) do
      set_player_health(ctx.zone, ctx.warrior, 1_000)

      :sys.replace_state(server(ctx), fn state ->
        update_in(state.player_info[ctx.warrior], fn info ->
          # The last hit is far ahead, so the shield does not regenerate.
          Map.merge(info, %{
            properties: Map.put(info.properties, 41, max / 1),
            shield: 1_000,
            shield_hit_at: System.monotonic_time(:millisecond) + 100_000_000
          })
        end)
      end)

      health = player(ctx.zone, ctx.warrior).health
      cast(ctx.zone, healer, spell, ctx.warrior)

      eventually(
        fn -> player(ctx.zone, ctx.warrior).health > health + 1_000 end,
        5_000,
        "the heal did not land"
      )

      {shield, _} = PlayerResources.shield_values(zone_state(ctx.zone).player_info[ctx.warrior])
      {player(ctx.zone, ctx.warrior).health - health, shield - 1_000}
    end

    defp server(%{zone: {world_id, instance}}),
      do: GenServer.whereis(Instance.via_tuple(world_id, instance))
  end

  defp healer, do: unit(1, %{102 => 0.0, 154 => 0.0})

  defp target(opts) do
    2
    |> unit(%{@conversion => 0.2})
    |> Map.merge(%{shield: 0, max_shield: 1_000, health: 5_000})
    |> Map.merge(Map.new(opts))
  end

  defp unit(guid, properties) do
    %{
      guid: guid,
      type: :player,
      faction: 167,
      level: 50,
      alive?: true,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties: properties
    }
  end

  defp heal(target), do: [@heal] |> run(target) |> elem(1)

  # The effects run one after the other, as the rows of one execution do.
  defp run(effects, target, healer \\ healer()) do
    world = %{effect_id: fn -> 1 end, random: &fixed/2}
    start = {[%{unit: target, flags: 2, effects: []}], [], []}

    {[%{effects: infos}], actions, []} =
      Enum.reduce(effects, start, &Caster.run_effect(&1, @spell, healer, &2, world))

    {infos, actions}
  end

  defp fixed(95, 103), do: 100
  defp fixed(1, 10_000), do: 1

  defp restored(actions) do
    {Enum.sum(for {:heal, 2, amount} <- actions, do: amount),
     Enum.sum(for {:heal_shield, 2, amount} <- actions, do: amount)}
  end

  defp threat(actions), do: Enum.sum(for {:heal_threat, 1, 2, amount} <- actions, do: amount)

  # `{log type, amount, overheal}` of each combat log of a shield heal (effect type 118).
  defp shield_logs(actions) do
    for {:to_all, :server_combat_log, packet} <- actions,
        {:ok, type, reader} = PacketReader.read_bits(PacketReader.new(packet), 6),
        {:ok, amount, reader} = PacketReader.read_uint32(reader),
        {:ok, overheal, reader} = PacketReader.read_uint32(reader),
        {:ok, _, reader} = PacketReader.read_uint32(reader),
        {:ok, 118, _} <- [PacketReader.read_bits(reader, 8)],
        do: {type, amount, overheal}
  end
end
