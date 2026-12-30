defmodule BezgelorWorld.Combat.EvadeClearsCooldownsTest do
  @moduledoc """
  A creature that gives up its fight has every ability up in the next one ("All cooldowns on NPC's should now be
  properly being cleared on evasion", PN-09/29/2015). Before, only its rotation's timers started again: the spell's own
  cooldown was still running, so a creature pulled again soon after stood for an ability that was refused.

  The creature is the Famished Boreal Snowstalker of `BezgelorWorld.Combat.CreatureAbilitiesTest`, with the Yeti's Melee
  Charged Attack (3943) as its ability.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.CreatureAbilities
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  @snowstalker 11441
  @charged_attack 3943
  @pos {1000.0, 10.0, 1000.0}
  @open_cast 987_654_322

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    CreatureAbilities.put_index(%{@snowstalker => {:designed, [@charged_attack]}})
    on_exit(fn -> CreatureAbilities.reload() end)
    {:ok, zone: zone, world_id: world_id}
  end

  defp now, do: System.monotonic_time(:millisecond)

  # Every timer runs for ten more minutes, and one cast still waits for its finish.
  defp used_up do
    until = now() + 600_000

    %{
      Caster.new()
      | cooldowns: %{@charged_attack => until},
        shared_cooldowns: %{7 => {@charged_attack, until}},
        cooldown_links: %{@charged_attack => 3942},
        charges: %{3614 => %{spent: 1, due_at: until, spell4_id: @charged_attack}},
        finishing: %{
          @open_cast => %{
            due: false,
            held: false,
            children: 0,
            parent: nil,
            aura_targets: [],
            impact_results: 0
          }
        }
    }
  end

  # A creature in a fight with a player 3 m away, its caster as `used_up/0`.
  defp fight(ctx) do
    player = enter_player(ctx.zone, 1, position: @pos, health: 1_000_000)
    guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), health: 1_000_000)
    view(guid, zone_state(ctx.zone).player_info[player].connection)
    {world_id, instance} = ctx.zone
    pid = GenServer.whereis(Instance.via_tuple(world_id, instance))

    :sys.replace_state(
      pid,
      &%{&1 | creature_casters: Map.put(&1.creature_casters, guid, used_up())}
    )

    Instance.creature_enter_combat(ctx.zone, guid, player)
    eventually(fn -> creature(ctx.zone, guid).ai.state == :combat end, 3_000, "never fought")
    {player, guid, pid}
  end

  defp caster(zone, guid), do: zone_state(zone).creature_casters[guid]

  # The Spell4 id of a ServerSpellStart (after the uint32 cast id, 18 bits).
  defp started?(packets, spell4) do
    Enum.any?(packets, fn {opcode, data} ->
      opcode == :server_spell_start and
        match?(
          {:ok, ^spell4, _},
          data
          |> PacketReader.new()
          |> PacketReader.read_uint32()
          |> elem(2)
          |> PacketReader.read_bits(18)
        )
    end)
  end

  test "evaded/1 ends the cooldowns and charges and keeps the casts that wait for their finish" do
    before = used_up()
    assert Caster.evaded(before) == %{Caster.new() | finishing: before.finishing}
  end

  test "an evade clears the cooldowns, an open cast still gets its finish, and the next fight has the ability",
       ctx do
    {player, guid, pid} = fight(ctx)

    # Past its leash: it gives up.
    move(ctx.zone, player, ahead(@pos, :math.pi(), 60.0))
    eventually(fn -> creature(ctx.zone, guid).ai.state != :combat end, 15_000, "never evaded")

    after_evade = caster(ctx.zone, guid)

    assert after_evade.cooldowns == %{},
           "a cooldown outlived the evade: #{inspect(after_evade.cooldowns)}"

    assert after_evade.shared_cooldowns == %{}
    assert after_evade.charges == %{}
    assert Map.has_key?(after_evade.finishing, @open_cast), "the open cast lost its finish"

    send(pid, {:creature_spell_finish, guid, @open_cast})
    assert_receive {:sent, 1, :server_spell_finish, <<@open_cast::little-32>>}, 2_000

    # Home, and pulled again.
    eventually(
      fn -> creature(ctx.zone, guid).ai.state in [:idle, :patrol] end,
      15_000,
      "never came home"
    )

    move(ctx.zone, player, @pos)
    flush_sent()
    Instance.creature_enter_combat(ctx.zone, guid, player)

    # (its first ability comes up 4 to 8 s after it reaches the player)
    eventually(
      fn -> started?(collect(200, 1), @charged_attack) end,
      14_000,
      "the ability was refused in the new fight"
    )

    assert_consistent(ctx.zone)
  end

  test "a creature that runs after its target and stays in the fight keeps its cooldowns", ctx do
    {player, guid, _pid} = fight(ctx)
    from = creature(ctx.zone, guid).entity.position

    # 25 m: far enough to run after, inside its leash of 40.
    move(ctx.zone, player, ahead(@pos, :math.pi(), 25.0))

    c =
      eventually(
        fn ->
          c = creature(ctx.zone, guid)
          if distance(CreatureCombat.current_position(c, now()), from) > 15.0, do: c
        end,
        15_000,
        "never ran after the player"
      )

    assert c.ai.state == :combat
    kept = caster(ctx.zone, guid)
    assert kept.cooldowns[@charged_attack] > now() + 500_000
    assert Map.has_key?(kept.shared_cooldowns, 7)
    assert Map.has_key?(kept.charges, 3614)
  end

  defp distance({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
end
