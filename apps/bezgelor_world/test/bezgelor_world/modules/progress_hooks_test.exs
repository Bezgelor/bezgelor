defmodule BezgelorWorld.Modules.ProgressHooksTest do
  @moduledoc """
  Issue #2309: what a server module is told of experience, deaths and rested experience, and what it can change, in a
  real zone: the hooks `xp_award`, `player_death` and `rest_accrual`.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias Bezgelor.Hooks.{PlayerDeath, XpAward}
  alias BezgelorCore.Entity
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Test.ModuleStub
  alias BezgelorWorld.Zone.{DeathHooks, Instance, PlayerQuests, XpFacts}

  @pos {1000.0, 10.0, 1000.0}
  # Famished Boreal Snowstalker, the creature `spawn_creature/3` makes.
  @snowstalker 11_441
  # Level 3 takes 1 150 experience: from 1 710 to 2 860 (XpPerLevel).
  @level_start 1_710

  setup do
    fall_damage = Application.get_env(:bezgelor_world, :fall_damage)
    Application.put_env(:bezgelor_world, :fall_damage, :on)
    {zone, world_id} = start_zone()
    me = 7_300_000 + System.unique_integer([:positive])

    on_exit(fn ->
      MemoryStore.reset(me)

      if fall_damage,
        do: Application.put_env(:bezgelor_world, :fall_damage, fall_damage),
        else: Application.delete_env(:bezgelor_world, :fall_damage)
    end)

    {:ok, zone: zone, world_id: world_id, me: me}
  end

  defp character(zone, guid), do: zone_state(zone).player_info[guid].character

  defp put_xp({world_id, instance}, guid, total) do
    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      put_in(state.player_info[guid].character[:total_xp], total)
    end)
  end

  defp chat?(id, text) do
    {:ok, writer} = ServerChat.write(ServerChat.system(text), PacketWriter.new())
    bytes = PacketWriter.to_binary(writer)

    receive do
      {:sent, ^id, :server_chat, ^bytes} -> true
    after
      1_000 -> false
    end
  end

  # A module that reports each award with who is near, and gives `amount` for it.
  defp report_awards(change) do
    test = self()

    ModuleStub.install(
      filter: [
        xp_award: fn award ->
          send(test, {:award, award, XpAward.near(award)})
          change.(award)
        end
      ]
    )
  end

  describe "experience" do
    test "a kill says what was killed, where, and who was near", ctx do
      guid = enter_player(ctx.zone, ctx.me, position: @pos)
      enter_player(ctx.zone, ctx.me + 1, position: ahead(@pos, 0.0, 20.0))
      enter_player(ctx.zone, ctx.me + 2, position: ahead(@pos, 0.0, 130.0))
      creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), health: 50)
      report_awards(&%{&1 | amount: 7})

      {:ok, :killed, _} = Instance.damage_creature(ctx.zone, creature, guid, 1_000)
      assert_receive {:award, award, near}, 2_000

      assert %XpAward{
               source: :kill,
               reason: 2,
               creature_id: @snowstalker,
               creature_level: 3,
               level: 3,
               level_adjusted: false,
               place: :open
             } = award

      assert award.character_id == ctx.me
      assert near == [ctx.me + 1]
      assert character(ctx.zone, guid).total_xp == 7
      # what the module was told is not kept with the player
      refute Map.has_key?(zone_state(ctx.zone).player_info[guid], :xp_facts)
    end

    test "what a match pays is not taken for a public event", ctx do
      guid = enter_player(ctx.zone, ctx.me, position: @pos)
      report_awards(& &1)
      Instance.grant_reward(ctx.zone, ctx.me, [{:xp, 100, 17}])
      assert_receive {:award, %XpAward{source: :match, creature_id: nil, place: :open}, []}, 2_000
      assert character(ctx.zone, guid).total_xp == 100
    end

    defp info(extra \\ %{}) do
      character = %{id: nil, level: 3, total_xp: @level_start, rest_bonus_xp: 50}
      Map.merge(%{character: character, xp_bonus: 0.0}, extra)
    end

    test "the reason names the source, and an instance's level is told apart" do
      report_awards(& &1)

      for {reason, source} <- [{2, :kill}, {3, :quest}, {17, :event}, {5, :other}] do
        PlayerQuests.grant_xp(info(), 10, reason)
        assert_received {:award, %XpAward{source: ^source, level_adjusted: false}, []}
      end

      PlayerQuests.grant_xp(info(%{effective_level: 1}), 10, 2)
      assert_received {:award, %XpAward{level: 3, level_adjusted: true}, []}
      # a Game Master's grant is offered to nobody
      PlayerQuests.grant_xp(info(), 10, 1)
      refute_received {:award, _, _}
    end

    test "an award without the rested bonus leaves the pool as it is" do
      {info, _} = PlayerQuests.grant_xp(info(), 100, 2)

      assert %{total_xp: @level_start + 150, rest_bonus_xp: 0} ==
               Map.take(info.character, [:total_xp, :rest_bonus_xp])

      report_awards(&%{&1 | rested: false})
      {info, _} = PlayerQuests.grant_xp(info(), 100, 2)

      assert %{total_xp: @level_start + 100, rest_bonus_xp: 50} ==
               Map.take(info.character, [:total_xp, :rest_bonus_xp])
    end

    test "for a hand-in, who is near is worked out before the zone goes on" do
      me = %Entity{guid: 1, position: {0.0, 0.0, 0.0}}
      near = %Entity{guid: 2, position: {60.0, 0.0, 80.0}}
      far = %Entity{guid: 3, position: {60.0, 1.0, 80.1}}
      dead = %Entity{near | guid: 4, health: 0}
      ghost = %Entity{near | guid: 5}
      players = Map.new(1..5, &{&1, %{character: %{id: &1 * 10}, ghost: nil}})

      state = %{
        zone_id: 426,
        entities: %{1 => me, 2 => near, 3 => far, 4 => dead, 5 => ghost},
        player_info: put_in(players[5].ghost, %{})
      }

      assert XpFacts.put(info(), state, 1, :now) == info()
      report_awards(& &1)
      %{xp_facts: %{near: fun}} = facts = XpFacts.put(info(), state, 1, :now)
      assert {:env, [[20]]} = Function.info(fun, :env)
      assert XpFacts.drop(facts) == info()
    end
  end

  describe "a death" do
    defp on_death(change),
      do: ModuleStub.install(filter: [player_death: change], event: [:player_death])

    test "takes the module's share of the level, and says so", ctx do
      guid = enter_player(ctx.zone, ctx.me, position: @pos)
      put_xp(ctx.zone, guid, 2_500)
      on_death(&%{&1 | xp_loss: 0.5, message: "That hurt."})

      assert {:ok, :killed} = Instance.death_admin(ctx.zone, guid, :kill)
      assert chat?(ctx.me, "That hurt.")

      assert chat?(
               ctx.me,
               "You lose 575 experience. The experience bar shows it when you next log in."
             )

      assert %{total_xp: 1_925, level: 3} = character(ctx.zone, guid)
      assert %{total_xp: 1_925, level: 3} = MemoryStore.dump(ctx.me)

      # the event has the death as the filters left it
      assert_receive {:bezgelor_event, :player_death, %PlayerDeath{} = death}

      assert %{
               cause: :gm,
               killer: nil,
               level: 3,
               place: :open,
               xp_loss: 0.5,
               message: "That hurt."
             } = death

      assert death.character_id == ctx.me
      refute Map.has_key?(zone_state(ctx.zone).player_info[guid], :gm_death)
    end

    test "never costs a level", ctx do
      guid = enter_player(ctx.zone, ctx.me, position: @pos)
      put_xp(ctx.zone, guid, @level_start + 40)
      on_death(&%{&1 | xp_loss: 1.0})
      assert {:ok, :killed} = Instance.death_admin(ctx.zone, guid, :kill)

      assert chat?(
               ctx.me,
               "You lose 40 experience. The experience bar shows it when you next log in."
             )

      assert %{total_xp: @level_start, level: 3} = character(ctx.zone, guid)
    end

    test "costs nothing when no module asks for it", ctx do
      guid = enter_player(ctx.zone, ctx.me, position: @pos)
      put_xp(ctx.zone, guid, 2_500)
      assert {:ok, :killed} = Instance.death_admin(ctx.zone, guid, :kill)
      assert character(ctx.zone, guid).total_xp == 2_500
    end

    test "by a creature says which", ctx do
      guid = enter_player(ctx.zone, ctx.me, position: @pos, health: 1_000, luck: false)
      creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), health: 1_000_000, level: 15)
      on_death(& &1)
      set_player_health(ctx.zone, guid, 1)
      Instance.creature_enter_combat(ctx.zone, creature, guid)

      assert_receive {:bezgelor_event, :player_death, %PlayerDeath{} = death}, 10_000
      assert %{cause: :creature, killer: %{type: :creature, creature_id: @snowstalker}} = death
    end

    test "by a fall is a fall", ctx do
      guid = enter_player(ctx.zone, ctx.me, position: @pos, health: 1_000)
      on_death(& &1)
      Instance.fall_landed(ctx.zone, guid, 60.0)

      assert_receive {:bezgelor_event, :player_death, %PlayerDeath{cause: :fall, killer: nil}},
                     2_000
    end

    test "by another player, or to get unstuck, is told apart too" do
      on_death(& &1)
      one = %{character: %{id: 10, name: "One", level: 5}}
      two = %{character: %{id: 20, name: "Two", level: 6}}

      state = %{
        zone_id: 426,
        entities: %{},
        player_info: %{1 => one, 2 => two},
        zone_creatures: %{creatures: %{}}
      }

      assert %{cause: :player, killer: %{type: :player, character_id: 20, name: "Two"}} =
               DeathHooks.for_modules(state, 1, 2)

      assert %{cause: :unknown, killer: nil} = DeathHooks.for_modules(state, 1, 99)
      stuck = put_in(state.player_info[1][:stuck_death], true)
      assert %{cause: :stuck, killer: nil} = DeathHooks.for_modules(stuck, 1, nil)
    end
  end

  describe "rested experience from an item" do
    test "a module may give less, never more, and what the pool holds stays" do
      test = self()
      pool = fn {info, _out} -> info.character.rest_bonus_xp end
      full = pool.(PlayerQuests.modify_rested_xp(info(), 0.5))
      assert full == 50 + 575

      for {amount, expected} <- [{0, 50}, {100, 150}, {1_000_000, full}] do
        ModuleStub.install(
          filter: [
            rest_accrual: fn accrual ->
              send(test, {:accrual, accrual})
              %{accrual | amount: amount}
            end
          ]
        )

        assert pool.(PlayerQuests.modify_rested_xp(info(), 0.5)) == expected
        assert_received {:accrual, %{source: :item, amount: 575, level: 3}}
      end

      # taking rested experience away is not an accrual
      assert pool.(PlayerQuests.modify_rested_xp(info(), -0.01)) < 50
      refute_received {:accrual, _}
    end
  end
end
