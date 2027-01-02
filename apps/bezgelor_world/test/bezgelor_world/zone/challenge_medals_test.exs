defmodule BezgelorWorld.Zone.ChallengeMedalsTest do
  @moduledoc """
  The zone pays each medal of a challenge when it is reached (`Zone.PlayerChallenges`): its experience, money and
  reputation, its reward track points, what a run does once, and the record a player who leaves before the run's end comes back to.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.Entity
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Progress.{Engine, Feed}
  alias BezgelorWorld.PublicEvent.Rewards
  alias BezgelorWorld.Zone.PlayerChallenges

  @moduletag :database

  @guid 0x2000_0001
  # Gronyx, tiers 3, 6 and 8.
  @challenge 77
  @completed [:bezgelor, :challenge, :completed]
  @medal [:bezgelor, :challenge, :medal]
  @points [:bezgelor, :reward, :track_points]
  # Supply Run, time-tiered.
  @supply_run 47

  setup do
    {_account, character} = account_with_character()
    me = self()
    handler = "challenge-medals-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      handler,
      [@completed, @medal, @points],
      fn event, _, meta, _ ->
        if meta[:character_id] == character.id, do: send(me, {:event, event, meta})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    %{character: character, effect: fn state, effect -> send(me, {:effect, effect}) && state end}
  end

  defp zone(character) do
    %{
      zone_id: 1387,
      instance_id: 1,
      zone_data: %{},
      spatial_grid: nil,
      player_challenges: %{},
      player_info: %{
        @guid => %{
          character_id: character.id,
          connection: self(),
          character: %{id: character.id, class: 1, faction_id: 167}
        }
      },
      entities: %{
        @guid => %Entity{
          guid: @guid,
          type: :player,
          name: "Medallist",
          level: 20,
          position: {0.0, 0.0, 0.0}
        }
      }
    }
  end

  defp entered(character, effect), do: PlayerChallenges.entered(zone(character), @guid, effect)

  defp gm(state, op, n \\ 1, effect) do
    {state, :ok} = PlayerChallenges.gm(state, @guid, op, @challenge, n, effect)
    state
  end

  defp started(character, effect),
    do: character |> entered(effect) |> gm(:unlock, effect) |> gm(:activate, effect)

  # What the zone was asked to pay and do since the last call.
  defp effects(got \\ []) do
    receive do
      {:effect, effect} -> effects([effect | got])
    after
      0 -> Enum.reverse(got)
    end
  end

  defp paid(effects, kind) do
    for {:reward, @guid, actions} <- effects,
        action <- actions,
        elem(action, 0) == kind,
        do: action
  end

  defp events(got \\ []) do
    receive do
      {:event, event, meta} when event != @points ->
        events([{event, meta.tiers, meta.first_gold} | got])
    after
      50 -> Enum.reverse(got)
    end
  end

  defp points(n) do
    for _ <- 1..n//1 do
      assert_receive {:event, @points, %{amount: amount}}, 5_000
      amount
    end
  end

  # The saves of a run are done one after the other; the last one started is the entry's.
  defp saved(state, character) do
    ref = Process.monitor(PlayerChallenges.get(state, @guid).saving)
    assert_receive {:DOWN, ^ref, :process, _, _}, 5_000
    BezgelorDb.Challenges.load(character.id)[@challenge]
  end

  test "a run to gold pays three medals, each with its own amounts, and counts once", ctx do
    state = started(ctx.character, ctx.effect)
    effects()

    state =
      for {n, tier} <- Enum.zip([3, 3, 2], 1..3), reduce: state do
        state ->
          {xp, credits} = Rewards.medal_amounts(Challenge.info(@challenge), tier, 20)
          state = gm(state, :advance, n, ctx.effect)
          done = effects()
          assert [{:xp, ^xp, _}] = paid(done, :xp)
          assert [{:medal_currency, 1, ^credits}] = paid(done, :medal_currency)
          # The Algoroc Accord, and The Exiles' 8 percent.
          assert paid(done, :reputation) == [{:reputation, 260, 150 * tier}, {:reputation, 903, 12 * tier}]
          state
      end

    got = events()
    assert got == [{@completed, 1, false}, {@medal, 2, false}, {@medal, 3, true}]

    assert %{completion_count: 1, best_tier: 3, last_tier: 3, reward_points: 300} =
             saved(state, ctx.character)
  end

  test "the first gold steps its achievements once, as a later medal too" do
    meta = %{character_id: 1, challenge_id: @challenge}

    assert [{1, done}] =
             Feed.translate(:challenge_completed, Map.merge(meta, %{tiers: 1, first_gold: false}))

    assert [] = Feed.translate(:challenge_medal, Map.merge(meta, %{tiers: 2, first_gold: false}))

    assert [{1, gold}] =
             Feed.translate(:challenge_medal, Map.merge(meta, %{tiers: 3, first_gold: true}))

    assert Engine.probes(done) ++ Engine.probes(gold) ==
             Engine.probes({:challenge, @challenge, 3, true})
  end

  test "the steps that ask for a challenge go on once a run", ctx do
    state = started(ctx.character, ctx.effect)
    effects()

    steps = fn -> for {:quest_advance, @guid, step, 1} <- effects(), do: step end
    state = gm(state, :advance, 3, ctx.effect)
    assert 21_212 in steps.()
    state = gm(state, :advance, 3, ctx.effect)
    assert steps.() == []
    gm(state, :advance, 2, ctx.effect)
    assert steps.() == []
  end

  test "a player who leaves after a medal keeps it, is paid nothing twice and finds the cooldown",
       ctx do
    state = started(ctx.character, ctx.effect) |> gm(:advance, 3, ctx.effect)
    assert %{completion_count: 1, best_tier: 1, reward_points: 100} = saved(state, ctx.character)
    effects()

    PlayerChallenges.removed(state, @guid)
    assert effects() == []

    state = entered(ctx.character, ctx.effect)
    s = PlayerChallenges.get(state, @guid).challenges
    refute Challenge.active?(s, @challenge)

    assert %{on_cooldown: true, current_tier: 1, completion_count: 1} =
             Challenge.entry(s, @challenge, System.system_time(:millisecond))
  end

  test "the clock after a medal pays nothing and the record is the last one saved", ctx do
    state = started(ctx.character, ctx.effect) |> gm(:advance, 6, ctx.effect)
    assert length(paid(effects(), :xp)) == 2

    p = PlayerChallenges.get(state, @guid)
    run = p.challenges.active[@challenge]
    challenges = %{p.challenges | active: %{@challenge => %{run | deadline: 0}}}
    state = put_in(state.player_challenges[@guid], %{p | challenges: challenges})

    state = PlayerChallenges.tick(state, ctx.effect)
    assert paid(effects(), :xp) == []
    refute Challenge.active?(PlayerChallenges.get(state, @guid).challenges, @challenge)
    assert %{completion_count: 1, last_tier: 2, reward_points: 200} = saved(state, ctx.character)
  end

  test "two players of a group each have their own medals of a challenge they share", ctx do
    {_account, other} = account_with_character()
    mate = 0x2000_0002
    state = started(ctx.character, ctx.effect)

    state = %{
      state
      | player_info:
          Map.put(state.player_info, mate, %{
            state.player_info[@guid]
            | character_id: other.id,
              character: %{id: other.id, class: 1}
          }),
        entities: Map.put(state.entities, mate, %{state.entities[@guid] | guid: mate})
    }

    state = PlayerChallenges.entered(state, mate, ctx.effect)

    state =
      Enum.reduce([:unlock, :activate], state, fn op, state ->
        {state, :ok} = PlayerChallenges.gm(state, mate, op, @challenge, 1, ctx.effect)
        state
      end)

    effects()
    paid_to = fn -> for {:reward, guid, _} <- effects(), do: guid end

    state = gm(state, :advance, 3, ctx.effect)
    assert paid_to.() == [@guid]

    {state, :ok} = PlayerChallenges.gm(state, mate, :advance, @challenge, 6, ctx.effect)
    assert paid_to.() == [mate, mate]

    assert %{tier: 1} = PlayerChallenges.running(state, @guid, @challenge)
    assert %{tier: 2} = PlayerChallenges.running(state, mate, @challenge)
  end

  test "the saves of a run are done in order: a medal's waits for the save before it", ctx do
    state = started(ctx.character, ctx.effect)
    saved(state, ctx.character)

    before = spawn(fn -> receive(do: (:done -> :ok)) end)
    state = put_in(state.player_challenges[@guid][:saving], before)
    state = gm(state, :advance, 3, ctx.effect)

    saving = PlayerChallenges.get(state, @guid).saving
    Process.sleep(100)
    assert Process.alive?(saving)
    assert %{best_tier: 0} = BezgelorDb.Challenges.load(ctx.character.id)[@challenge]

    send(before, :done)
    assert %{best_tier: 1} = saved(state, ctx.character)
  end

  test "each medal gives 100 reward track points", ctx do
    state = started(ctx.character, ctx.effect)

    Enum.reduce([3, 3, 2], state, fn n, state ->
      state = gm(state, :advance, n, ctx.effect)
      assert points(1) == [100]
      state
    end)

    refute_receive {:event, @points, _}, 100
  end

  test "a time-tiered run ended with gold is one medal: one completion, the points of three",
       ctx do
    state = entered(ctx.character, ctx.effect)

    state =
      Enum.reduce([:unlock, :activate], state, fn op, state ->
        {state, :ok} = PlayerChallenges.gm(state, @guid, op, @supply_run, 1, ctx.effect)
        state
      end)

    effects()
    {_state, :ok} = PlayerChallenges.gm(state, @guid, :advance, @supply_run, 1, ctx.effect)
    assert points(1) == [300]
    refute_receive {:event, @points, _}, 100
    assert events() == [{@completed, 3, true}]

    done = effects()
    assert [_] = paid(done, :xp)
    assert paid(done, :reputation) == [{:reputation, 261, 450}, {:reputation, 903, 36}]
    assert Enum.count(done, &(&1 == {:quest_advance, @guid, 21_212, 1})) == 1
  end

  test "a GM cannot set a run back to have its medal paid again", ctx do
    state = started(ctx.character, ctx.effect) |> gm(:advance, 3, ctx.effect)
    effects()
    state |> gm(:advance, -3, ctx.effect) |> gm(:advance, 2, ctx.effect)
    assert paid(effects(), :xp) == []
  end

  describe "the end of the clock" do
    # The run with its clock `ms` from now.
    defp ending(state, ms) do
      at = System.system_time(:millisecond) + ms
      path = [:player_challenges, @guid, Access.key(:challenges), Access.key(:active), @challenge, :deadline]
      {put_in(state, path, at), at}
    end

    defp running?(state), do: Map.has_key?(PlayerChallenges.get(state, @guid).challenges.active, @challenge)

    test "a tick sets a timer for it, and the run ends by that, once, with its medal", ctx do
      state = ctx.character |> started(ctx.effect) |> gm(:advance, 3, ctx.effect)
      {state, at} = ending(state, 1_500)
      Process.send_after(self(), :clock_end, max(at - System.system_time(:millisecond), 0))
      state = PlayerChallenges.tick(state, ctx.effect)
      assert running?(state)
      # Whichever comes first: the message is there before the clock's end.
      assert {:challenge_clock, @guid, ^at} =
               (receive do
                  {:challenge_clock, _, _} = message -> message
                  :clock_end -> :late
                after
                  5_000 -> :none
                end)


      state = PlayerChallenges.clock(state, @guid, at, ctx.effect)
      refute running?(state)
      assert %{best_tier: 1, completion_count: 1} = saved(state, ctx.character)
      events()
      effects()

      # The timer of the tick before, and the next tick: nothing is left to end.
      state = PlayerChallenges.clock(state, @guid, at, ctx.effect)
      state = PlayerChallenges.tick(state, ctx.effect)
      assert events() == [] and effects() == []
      assert %{completion_count: 1} = saved(state, ctx.character)
    end

    test "a medal won after the timer was set is kept", ctx do
      {state, at} = ctx.character |> started(ctx.effect) |> ending(1_500)
      state = state |> PlayerChallenges.tick(ctx.effect) |> gm(:advance, 3, ctx.effect)
      state = PlayerChallenges.clock(state, @guid, at, ctx.effect)
      refute running?(state)
      assert %{best_tier: 1, completion_count: 1} = saved(state, ctx.character)
    end

    test "the timer of a run that was started again does nothing to the new one", ctx do
      {state, at} = ctx.character |> started(ctx.effect) |> ending(1_900)
      state = state |> gm(:abandon, ctx.effect) |> gm(:activate, ctx.effect)
      assert running?(PlayerChallenges.clock(state, @guid, at, ctx.effect))
    end

    test "a run with time left gets no timer", ctx do
      ctx.character |> started(ctx.effect) |> PlayerChallenges.tick(ctx.effect)
      refute_receive {:challenge_clock, _, _}, 50
    end
  end

end
