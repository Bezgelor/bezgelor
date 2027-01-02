defmodule BezgelorWorld.Combat.PetsFightPlayersTest do
  @moduledoc """
  A class pet attacks a player where its owner may hurt them (GitHub #4293: "the Artillerybot does not auto-attack the
  opponent during a duel"): the opponent of an active duel and the other team of a running match, by order and by stance
  as it attacks creatures (`Zone.Pets` `player_target/3`), and nobody else. It found its targets among creatures only.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Entity
  alias BezgelorWorld.Spell.AuraEffects
  alias BezgelorWorld.Zone.{Creatures, Duels, Instance, Pets, PlayerAuras, PvpHooks}

  @owner 0x2000_0001
  @rival 0x2000_0002
  # Artillerybot (Exile): its summon and its Creature2; its attack reaches 30 m.
  @bot_summon 42_814
  @bot 59_846
  @swarm_summon 55_674
  @phantom 52_772
  # The captured dagun that goes along with a player for a quest.
  @dagun 34_942

  @assist 1
  @stay 2
  @passive 4
  @defensive 8
  @aggressive 16

  # Built at start-up on a server; left lazy, the zone's first attack waits 2 to 3 s for them.
  setup_all do
    BezgelorWorld.Warmup.run()
    :ok
  end

  describe "whom a pet attacks" do
    # The client's texts 563859 to 563867: Assist "any foe that enters combat with you", Defensive "any foes that attack
    # you", Aggressive "all foes which are within their agro range", Passive "never enter combat", Stay "remain out of
    # combat".
    test "in a duel the opponent, selected or not, on Assist, Defensive and Aggressive and not on Passive or Stay" do
      state = state() |> with_bot() |> duel()

      for {what, state} <- [{"selected", state}, {"not selected", select(state, nil)}] do
        for stance <- [@assist, @defensive, @aggressive],
            do:
              assert(
                casts_at(in_stance(state, stance), @rival) != [],
                "stance #{stance} left the opponent alone (#{what})"
              )

        for stance <- [@passive, @stay],
            do:
              assert(
                casts_at(in_stance(state, stance), @rival) == [],
                "stance #{stance} attacked the opponent (#{what})"
              )
      end
    end

    test "on the order in a duel, whatever its stance, until Stop" do
      state = state() |> with_bot() |> duel() |> in_stance(@passive)
      ordered = Pets.order(state, @owner, {:command, 0}, now())

      assert casts_at(ordered, @rival) != [],
             "the attack order did not send the bot at the opponent"

      assert casts_at(Pets.order(ordered, @owner, {:command, 1}, now()), @rival) == []
    end

    # "Commands your pets to stop their current actions and return to you" (text 563856).
    test "after Stop not the opponent, selected or not, until a change of stance, the attack order or the opponent's blow" do
      for {what, target} <- [{"selected", @rival}, {"not selected", nil}],
          stance <- [@assist, @defensive, @aggressive] do
        state = state() |> with_bot() |> duel() |> select(target) |> in_stance(stance)
        stopped = Pets.order(state, @owner, {:command, 1}, now() - 1)
        {held, casts} = ticks(stopped)
        assert casts == [], "stance #{stance}, #{what}: Stop did not hold"

        # The owner's own hit, which a shot of the bot under way is too, does not end it; the opponent's does.
        {own, false} = PvpHooks.damaged(held, @rival, @owner, 5)

        assert casts_at(own, @rival) == [],
               "stance #{stance}, #{what}: the bot's own shot ended Stop"

        for hit <- [&PvpHooks.damaged/4, &PvpHooks.absorbed/4] do
          {struck, false} = hit.(held, @owner, @rival, 5)

          assert casts_at(struck, @rival) != [],
                 "stance #{stance}, #{what}: the opponent's blow did not end Stop"
        end

        assert held
               |> select(@rival)
               |> Pets.order(@owner, {:command, 0}, now())
               |> casts_at(@rival) != []

        {passive, _} = held |> in_stance(@passive) |> ticks()

        assert casts_at(in_stance(passive, stance), @rival) != [],
               "stance #{stance}, #{what}: a change of stance did not end Stop"
      end
    end

    test "a Stop is over with the duel it was given in" do
      stopped = state() |> with_bot() |> duel() |> Pets.order(@owner, {:command, 1}, now())

      {over, _} =
        stopped
        |> put_in([:player_info, @owner, :duel_opponent], nil)
        |> put_in([:player_info, @rival, :duel_opponent], nil)
        |> ticks()

      assert casts_at(duel(over), @rival) != []
    end

    test "nobody outside a duel or a match, by order or stance" do
      state = with_bot(state())
      assert no_stance_attacks?(state, @rival)

      # Another player's duel is not its owner's.
      others = put_in(state.player_info[@rival][:duel_opponent], @owner + 7)
      assert no_stance_attacks?(others, @rival)
    end

    test "no longer the opponent once the duel is over, an order given in it included" do
      state = state() |> with_bot() |> duel()
      state = Pets.order(state, @owner, {:command, 0}, now())
      assert casts_at(state, @rival) != []

      over =
        state
        |> put_in([:player_info, @owner, :duel_opponent], nil)
        |> put_in([:player_info, @rival, :duel_opponent], nil)

      assert casts_at(over, @rival) == [], "it went on after the duel"
    end

    test "no opponent that is dead, in stealth, gone from the zone, or more than 40 m from its owner" do
      state = state() |> with_bot() |> duel()
      stealth = %{{1, 1} => %{caster_guid: @rival, spell4_id: 1, stealth: true}}

      for {why, changed} <- [
            {"dead", put_in(state.entities[@rival].health, 0)},
            {"in stealth", put_in(state.player_info[@rival][:auras], stealth)},
            {"gone",
             state
             |> update_in([:player_info], &Map.delete(&1, @rival))
             |> update_in([:entities], &Map.delete(&1, @rival))},
            {"41 m away", put_in(state.entities[@rival].position, {100.0, 0.0, 59.0})}
          ],
          do: assert(no_stance_attacks?(changed, @rival), "attacked one #{why}")
    end

    test "a pet that is no bot (Spectral Swarm's Phantom) attacks the opponent its owner has selected" do
      spec = %{
        effect: %{dataBits00: @phantom, durationTime: 10_000},
        spell4_id: @swarm_summon,
        cast_root: 2
      }

      state = Pets.summon(state(), @owner, spec)

      assert casts_at(state, @rival) == []
      assert casts_at(duel(state), @rival) != []
    end

    test "a quest's companion fights no player" do
      state = state() |> Pets.companion(@owner, @dagun, {100.0, 0.0, 101.0}) |> duel()
      assert [companion] = Map.keys(state.player_info[@owner].pets)

      {state, _casts} = ticks(state)
      refute match?({@rival, _, _, _}, state.zone_creatures.creatures[companion][:target_seen])
    end
  end

  describe "in a match" do
    test "an Aggressive bot attacks the other team, one on Assist or Defensive only who fights its owner" do
      state = state() |> with_bot() |> match(0, 1)

      assert casts_at(in_stance(state, @aggressive), @rival) != []

      assert casts_at(in_stance(state, @assist), @rival) == [],
             "it attacked a player that was only selected"

      assert casts_at(in_stance(state, @defensive), @rival) == []

      # The rival's hit on the owner's shield, or the owner's on the rival's.
      for {victim, attacker} <- [{@owner, @rival}, {@rival, @owner}],
          stance <- [@assist, @defensive] do
        {hit, true} = PvpHooks.absorbed(state, victim, attacker, 5)

        assert casts_at(in_stance(hit, stance), @rival) != [],
               "stance #{stance}: a fight did not bring the bot in"
      end
    end

    test "the exchange is over 10 s after the last hit, and when one of the two dies" do
      {state, true} = state() |> match(0, 1) |> PvpHooks.absorbed(@rival, @owner, 5)

      assert PvpHooks.fighting?(state, @owner, @rival, now())
      refute PvpHooks.fighting?(state, @owner, @rival, now() + 10_001)
      refute PvpHooks.fighting?(state, @owner, @rival + 1, now())

      dead = PvpHooks.died(state, @rival, @owner, fn state, _effect -> state end)
      refute PvpHooks.fighting?(dead, @owner, @rival, now())
      refute PvpHooks.fighting?(dead, @rival, @owner, now())
      refute PvpHooks.fighting?(put_in(state.pvp[:truce], true), @owner, @rival, now())
    end

    test "no teammate, and nobody before the match runs or in a truce" do
      state = with_bot(state())
      assert no_stance_attacks?(match(state, 0, 0), @rival), "it attacked a teammate"

      waiting =
        state
        |> match(0, 1)
        |> put_in([:player_info, @owner, :pvp_active], false)
        |> put_in([:player_info, @rival, :pvp_active], false)

      assert no_stance_attacks?(waiting, @rival), "it attacked before the match ran"
    end
  end

  # The other side's bot is attacked as its owner is (it is hurtable: `Pets.hurtable?/1`).
  test "a bot on Assist attacks the opponent's bot its owner has selected, in the duel only" do
    state = with_bot(state())
    spec = %{effect: %{dataBits00: @bot, durationTime: 0}, spell4_id: @bot_summon, cast_root: 5}
    state = Pets.summon(state, @rival, spec)
    [theirs] = Map.keys(state.player_info[@rival].pets)
    state = select(state, theirs)

    assert casts_at(state, theirs) == []
    state = duel(state)
    assert casts_at(state, theirs) != []

    # 43 m from the owner, as with the opponent: by stance and by order. (Beside its own owner, whom it would walk back to.)
    far =
      state
      |> put_in([:entities, @rival, Access.key(:position)], {100.0, 0.0, 55.0})
      |> put_in(
        [:zone_creatures, Access.key(:creatures), theirs, :entity, Access.key(:position)],
        {100.0, 0.0, 57.0}
      )

    assert no_stance_attacks?(far, theirs), "it went after a pet 43 m from its owner"
  end

  describe "in a zone" do
    setup do
      {zone, _world_id} = start_zone()
      engineer = enter_player(zone, 1, class: 2, level: 50, health: 100_000, report: false)

      warrior =
        enter_player(zone, 2,
          class: 1,
          level: 50,
          health: 100_000,
          report: false,
          position: {1000.0, 10.0, 990.0}
        )

      Instance.cast_spell(zone, engineer, %{
        spell4_id: @bot_summon,
        target_id: engineer,
        user_initiated: false
      })

      bot =
        eventually(fn ->
          zone_state(zone).player_info[engineer][:pets]
          |> Kernel.||(%{})
          |> Map.keys()
          |> List.first()
        end)

      %{zone: zone, engineer: engineer, warrior: warrior, bot: bot}
    end

    test "the Artillerybot hurts the opponent of its owner's duel, and its last hit wins the duel",
         ctx do
      start_duel(ctx.zone, ctx.engineer, ctx.warrior)

      # (its owner does nothing)
      eventually(
        fn -> player(ctx.zone, ctx.warrior).health < 100_000 end,
        30_000,
        "the bot did not hurt the opponent"
      )

      set_player_health(ctx.zone, ctx.warrior, 1)
      over? = fn -> zone_state(ctx.zone).player_info[ctx.warrior][:duel_opponent] == nil end
      eventually(over?, 30_000, "the bot's hit did not end the duel")
      # Defeated, not killed.
      assert player(ctx.zone, ctx.warrior).health >= 1
    end

    test "what the bot left on the opponent ends with the duel", ctx do
      start_duel(ctx.zone, ctx.engineer, ctx.warrior)
      Instance.pet_order(ctx.zone, ctx.engineer, {:stance, 0, @passive})
      stranger = 0x4000_0123

      # A pet that was replaced or whose time was up.
      gone = 0x4000_0124

      leave_aura(ctx.zone, ctx.warrior, %{guid: ctx.bot, owner_guid: ctx.engineer}, 900_001)
      leave_aura(ctx.zone, ctx.warrior, %{guid: gone, owner_guid: ctx.engineer}, 900_002)
      leave_aura(ctx.zone, ctx.warrior, %{guid: stranger}, 900_003)
      casters = aura_casters(ctx.zone, ctx.warrior)
      assert ctx.bot in casters and gone in casters

      Instance.duel(ctx.zone, ctx.engineer, :forfeit)

      eventually(
        fn -> ctx.bot not in aura_casters(ctx.zone, ctx.warrior) end,
        10_000,
        "the bot's effect outlived the duel"
      )

      assert gone not in aura_casters(ctx.zone, ctx.warrior),
             "the effect of a pet that is gone outlived the duel"

      assert stranger in aura_casters(ctx.zone, ctx.warrior)
    end
  end

  # -- a zone's state, without its process -------------------------------------------------------

  # The owner, and another player 10 m in front of it whom the owner has selected.
  defp state do
    player = fn guid, z ->
      %Entity{
        guid: guid,
        type: :player,
        position: {100.0, 0.0, z},
        rotation: {0.0, 0.0, 0.0},
        level: 20,
        health: 1000,
        max_health: 1000
      }
    end

    info = %{connection: self(), character: %{faction_id: 166}, pets: %{}}

    %{
      zone_creatures: Creatures.new(1),
      creature_casters: %{},
      players_in_combat: MapSet.new([@owner, @rival]),
      entities: %{@owner => player.(@owner, 100.0), @rival => player.(@rival, 90.0)},
      player_info: %{@owner => Map.put(info, :target, @rival), @rival => info}
    }
  end

  defp with_bot(state) do
    spec = %{effect: %{dataBits00: @bot, durationTime: 0}, spell4_id: @bot_summon, cast_root: 1}
    Pets.summon(state, @owner, spec)
  end

  # What `Zone.DuelHooks` keeps while a duel is active.
  defp duel(state) do
    state
    |> put_in([:player_info, @owner, :duel_opponent], @rival)
    |> put_in([:player_info, @rival, :duel_opponent], @owner)
  end

  # What `Zone.PvpHooks` keeps while a match runs.
  defp match(state, owners_team, rivals_team) do
    pvp = %{state: :in_progress, match_id: 1, stats: %{}, damaged_by: %{}}
    state = Map.merge(state, %{pvp: pvp, zone_id: 1, instance_id: 1})

    for {guid, team} <- [{@owner, owners_team}, {@rival, rivals_team}], reduce: state do
      state ->
        update_in(state.player_info[guid], &Map.merge(&1, %{pvp_team: team, pvp_active: true}))
    end
  end

  defp select(state, guid), do: put_in(state.player_info[@owner][:target], guid)
  defp in_stance(state, stance), do: Pets.order(state, @owner, {:stance, 0, stance}, now())
  defp now, do: System.monotonic_time(:millisecond)

  # 3 s of ticks: the state after them and the casts.
  defp ticks(state) do
    start = now()

    Enum.reduce(0..12, {state, []}, fn n, {state, all} ->
      {state, casts} = Pets.tick(state, start + n * 250)
      {state, all ++ casts}
    end)
  end

  defp casts_at(state, target),
    do: for({_pet, %{target_id: ^target} = cast} <- state |> ticks() |> elem(1), do: cast)

  defp no_stance_attacks?(state, target) do
    ordered = Pets.order(state, @owner, {:command, 0}, now())

    states = [
      ordered | Enum.map([@assist, @stay, @defensive, @aggressive], &in_stance(state, &1))
    ]

    Enum.all?(states, &(casts_at(&1, target) == []))
  end

  # -- a running zone ----------------------------------------------------------------------------

  defp start_duel({world_id, instance} = zone, challenger, opponent) do
    Instance.set_target(zone, challenger, opponent)
    Instance.duel(zone, challenger, :initiate)
    Instance.duel(zone, opponent, :accept)
    duel = eventually(fn -> Duels.duel_of(zone_state(zone).duels, challenger) end)
    # (the countdown is 5 s; it ends now)
    send(
      GenServer.whereis(Instance.via_tuple(world_id, instance)),
      {:duel_timer, duel.id, :countdown}
    )

    eventually(fn -> zone_state(zone).player_info[challenger][:duel_opponent] == opponent end)
  end

  # A lasting effect of `caster` on the player.
  defp leave_aura({world_id, instance}, guid, caster, id) do
    modifier = %{property: 48, flat: 1.0, percentage: 0.0, per_level: 0.0, priority: 0}
    aura = AuraEffects.aura(%{id: id}, id, %{id: id}, caster, %{modifier: modifier})

    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world_id, instance)), fn state ->
      {info, _, _} = PlayerAuras.apply(state.player_info[guid], guid, aura, now())
      put_in(state.player_info[guid], info)
    end)
  end

  defp aura_casters(zone, guid),
    do:
      for(
        {_id, aura} <- zone_state(zone).player_info[guid][:auras] || %{},
        do: aura[:caster_guid]
      )
end
