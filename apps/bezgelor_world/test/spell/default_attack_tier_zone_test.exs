defmodule BezgelorWorld.Spell.DefaultAttackTierZoneTest do
  @moduledoc """
  The tier of a click's builder in a real zone: it is the active action set's, and it follows a change of the tier
  and of the action set. (The spells of every class are in `default_attack_tier_test.exs`.)
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Persistence, Wallet}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @id 7_756
  @pos {1000.0, 10.0, 1000.0}
  @relentless 18_309
  @tier_0 32_078
  @tier_8 48_050

  setup do
    previous = Application.fetch_env(:bezgelor_world, :ability_store)
    Application.put_env(:bezgelor_world, :ability_store, :memory)
    Persistence.reset(@id)
    Wallet.set_memory(@id, 0)

    on_exit(fn ->
      Persistence.reset(@id)

      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :ability_store, value)
        :error -> Application.delete_env(:bezgelor_world, :ability_store)
      end
    end)

    packet_log()
    {zone, _world_id} = start_zone()
    sword = [%{item_id: 81_346, slot: 16}]
    opts = [class: 1, level: 50, position: @pos, health: 1_000_000, equipped: sword]
    # (With nobody to hit: an action set cannot be changed in combat.)
    {:ok, zone: zone, player: enter_player(zone, @id, opts)}
  end

  test "a click casts the active set's tier, before and after a change of the tier and of the set",
       ctx do
    place(ctx, 0, 1)
    assert first_blow(ctx) == @tier_0

    place(ctx, 0, 9)
    assert first_blow(ctx) == @tier_8

    place(ctx, 1, 1)
    activate(ctx, 1)
    assert first_blow(ctx) == @tier_0

    activate(ctx, 0)
    assert first_blow(ctx) == @tier_8
  end

  # Put Relentless Strikes on the set `index` at `tier`.
  defp place(ctx, index, tier) do
    packet = %ClientRequestActionSetChanges{
      actions: [@relentless],
      action_set_index: index,
      action_tiers: [{@relentless, tier}]
    }

    eventually(fn ->
      Instance.spec_request(ctx.zone, ctx.player, {:changes, packet})
      set = info(ctx).spec.sets[index]
      set != nil and set.slots[0] == @relentless and Map.get(set.tiers, @relentless, 1) == tier
    end)
  end

  defp activate(ctx, index) do
    eventually(fn ->
      Instance.spec_request(ctx.zone, ctx.player, {:set_spec, index})
      info(ctx).spec.active == index
    end)
  end

  # A click with no combo or cooldown left over: the builder it casts, as the client is told.
  defp first_blow(ctx) do
    {world_id, instance} = ctx.zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(
        state.player_info[ctx.player].caster,
        &%{&1 | global_cooldowns: %{}, thresholds: %{}}
      )
    end)

    flush_sent()
    Instance.default_attack(ctx.zone, ctx.player)

    collect(1_000, @id)
    |> Enum.find_value(fn
      {:server_spell_start, data} -> builder(data)
      _ -> nil
    end)
  end

  defp builder(data) do
    {:ok, _cast, r} = data |> PacketReader.new() |> PacketReader.read_uint32()
    {:ok, spell4, _} = PacketReader.read_bits(r, 18)
    if spell4 in [@tier_0, @tier_8], do: spell4
  end

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]
end
