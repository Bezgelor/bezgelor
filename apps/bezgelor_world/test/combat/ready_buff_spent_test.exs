defmodule BezgelorWorld.Combat.ReadyBuffSpentTest do
  @moduledoc """
  An ability that a proc makes ready spends its ready buff when it is used, in a real zone instance.

  Atomic Spear, Breaching Strikes, Atomize and Dual Shock force-remove theirs by a row of their own and Flame
  Burst casts its remover. Feedback's remover (70461) is cast by no row: `Spell.DesignedLinks.on_finish_self/1`.
  Checked each time: the buff is off the player long before its 5 s are over, the client was told so for the very
  cast that put it on (what its icon and the bar's ready state follow), and a second press is refused.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Spell.{Caster, DesignedLinks}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @position {1000.0, 10.0, 1000.0}
  @feedback 26_059
  @feedback_ready 70_459
  @feedback_remover 70_461
  # CastResult "caster cast prerequisite not met".
  @not_ready 0x97

  # {name, class, Spell4Base, ready buff}
  @abilities [
    {"Atomic Spear", 1, 18_360, 50_150},
    {"Breaching Strikes", 1, 18_580, 54_378},
    {"Feedback", 2, 26_059, 70_459},
    {"Atomize", 4, 25_692, 54_913},
    {"Dual Shock", 4, 47_807, 59_037},
    {"Flame Burst", 7, 30_666, 69_706}
  ]

  setup do
    Application.put_env(:bezgelor_world, :innate_passives, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :innate_passives, false) end)
    packet_log()
    {zone, world} = start_zone()
    {:ok, zone: zone, world: world}
  end

  for {{name, class, base, ready}, index} <- Enum.with_index(@abilities) do
    test "#{name} spends its ready buff", ctx do
      id = 6_300 + unquote(index)
      ready = unquote(ready)
      {player, foe} = fighter(ctx, id, unquote(class))
      {:ok, %{id: rank}} = Store.get_spell4_for_tier(unquote(base), 1)

      cast_id = light(ctx, id, player, ready)
      use_it(ctx, id, player, foe, unquote(base), rank, 1)
      assert_spent(ctx, id, player, ready, cast_id)

      end_cooldowns(ctx, player)
      flush_sent()
      cast(ctx.zone, player, unquote(base), foe, 2)
      assert_receive {:sent, ^id, :server_spell_cast_result, result}, 1_000
      assert result_of(result) == {2, rank, @not_ready}
    end
  end

  test "Feedback spends its ready buff when it strikes nothing", ctx do
    {player, _foe} = fighter(ctx, 6_320, 2, 500.0)
    {:ok, %{id: rank}} = Store.get_spell4_for_tier(@feedback, 1)
    cast_id = light(ctx, 6_320, player, @feedback_ready)
    use_it(ctx, 6_320, player, 0, @feedback, rank, 1)
    assert_spent(ctx, 6_320, player, @feedback_ready, cast_id)
  end

  test "a new ready buff after a use makes Feedback ready again", ctx do
    id = 6_321
    {player, foe} = fighter(ctx, id, 2)
    {:ok, %{id: rank}} = Store.get_spell4_for_tier(@feedback, 1)
    first = light(ctx, id, player, @feedback_ready)
    use_it(ctx, id, player, foe, @feedback, rank, 1)
    assert_spent(ctx, id, player, @feedback_ready, first)

    end_cooldowns(ctx, player)
    second = light(ctx, id, player, @feedback_ready)
    assert second != first
    use_it(ctx, id, player, foe, @feedback, rank, 2)
    assert_spent(ctx, id, player, @feedback_ready, second)
  end

  test "a Feedback refused while it cools down keeps the ready buff", ctx do
    id = 6_322
    {player, foe} = fighter(ctx, id, 2)
    {:ok, %{id: rank}} = Store.get_spell4_for_tier(@feedback, 1)
    first = light(ctx, id, player, @feedback_ready)
    use_it(ctx, id, player, foe, @feedback, rank, 1)
    assert_spent(ctx, id, player, @feedback_ready, first)

    light(ctx, id, player, @feedback_ready)
    flush_sent()
    cast(ctx.zone, player, @feedback, foe, 2)
    assert_receive {:sent, ^id, :server_spell_cast_result, result}, 1_000
    assert {2, ^rank, reason} = result_of(result)
    assert reason != @not_ready
    Process.sleep(300)
    assert aura(ctx, player, @feedback_ready)
  end

  test "every rank of Feedback casts the remover, which takes off its ready buff" do
    {:ok, %{base_spell_id: ready_base}} = Store.get(:spells, @feedback_ready)

    assert [%{effectType: 80, dataBits00: 3, dataBits01: ^ready_base}] =
             Store.get_spell4_effects(@feedback_remover)

    for tier <- 1..9 do
      {:ok, spell4} = Store.get_spell4_for_tier(@feedback, tier)
      assert DesignedLinks.on_finish_self(spell4) == [@feedback_remover], "tier index #{tier}"
    end
  end

  # -- helpers --------------------------------------------------------------------------------------

  # A level 50 player with full resources and a passive foe `distance` m in front. The bar is empty: the class
  # passives ready an ability only while it is slotted, and a lucky hit or heal of the use itself (Dual Shock's
  # Multi-Heal) would put the ready buff back on.
  defp fighter(%{zone: {world, instance} = zone} = ctx, id, class, distance \\ 3.0) do
    Persistence.reset(id)
    player = enter_player(zone, id, class: class, level: 50, health: 100_000, position: @position)

    foe =
      spawn_creature(ctx.world, ahead(@position, 0.0, distance), level: 50, health: 10_000_000)

    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))

    # The class passives land a moment after entering (the Warrior's stance empties Kinetic Energy).
    Process.sleep(500)

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[player], fn info ->
        vitals =
          Map.merge(Map.get(info, :vitals) || %{}, %{6 => 1000, 8 => 100, 9 => 100, 15 => 1000})

        %{info | spells: Map.put(info.spells, :action_set, []), vitals: vitals}
      end)
    end)

    view(foe, zone_state(zone).player_info[player].connection)
    Instance.set_target(zone, player, foe)
    {player, foe}
  end

  # Puts the ready buff on and gives the cast id the client knows it by.
  defp light(ctx, id, player, ready) do
    flush_sent()
    cast(ctx.zone, player, {:spell4, ready}, player, 0)

    lit =
      eventually(
        fn -> aura(ctx, player, ready) end,
        2_000,
        "the ready buff #{ready} did not go on"
      )

    assert lit.duration >= 5_000
    started(id, ready)
  end

  defp use_it(ctx, id, player, foe, base, rank, n) do
    flush_sent()
    cast(ctx.zone, player, base, foe, n)
    started(id, rank)
  end

  # The cast id of the next ServerSpellStart of `spell4` sent to player `id`.
  defp started(id, spell4) do
    receive do
      {:sent, ^id, :server_spell_start, <<cast_id::little-32, _::binary>> = data} ->
        {:ok, _, reader} = PacketReader.read_uint32(PacketReader.new(data))

        case PacketReader.read_bits(reader, 18) do
          {:ok, ^spell4, _} -> cast_id
          _ -> started(id, spell4)
        end
    after
      2_000 -> flunk("no ServerSpellStart of #{spell4}")
    end
  end

  # Within 1.5 s, where the buff would run 5 s or more.
  defp assert_spent(ctx, id, player, ready, cast_id) do
    eventually(
      fn -> is_nil(aura(ctx, player, ready)) end,
      1_500,
      "the use left ready buff #{ready} on"
    )

    sent = collect(200, id)

    assert Enum.any?(sent, fn
             {:server_spell_buff_remove_single,
              <<^cast_id::little-32, ^player::little-32, _::binary>>} ->
               true

             {:server_spell_buff_remove,
              <<^cast_id::little-32, 1::little-32, ^player::little-32, _::binary>>} ->
               true

             _ ->
               false
           end),
           "the client was not told that ready buff #{ready} (cast #{cast_id}) is off: #{inspect(Enum.map(sent, &elem(&1, 0)))}"
  end

  defp aura(ctx, player, spell4) do
    auras = zone_state(ctx.zone).player_info[player][:auras] || %{}
    Enum.find(Map.values(auras), &(&1.spell4_id == spell4))
  end

  # Every cooldown over, the global one too: a second press is then up to the ready buff alone.
  defp end_cooldowns(%{zone: {world, instance}}, player) do
    Process.sleep(1_600)

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[player].caster, fn caster ->
        {caster, _ended} = Caster.reset_cooldowns(caster, System.monotonic_time(:millisecond))
        caster
      end)
    end)
  end

  defp result_of(data) do
    {:ok, n, reader} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell4, reader} = PacketReader.read_bits(reader, 18)
    {:ok, result, _} = PacketReader.read_bits(reader, 9)
    {n, spell4, result}
  end
end
