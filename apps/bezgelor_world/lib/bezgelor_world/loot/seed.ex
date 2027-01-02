defmodule BezgelorWorld.Loot.Seed do
  @moduledoc """
  TEST-ONLY fixed loot seed, so that a test over the wire can assert exactly what a kill drops, who
  wins a roll and which gear a public event's reward gives.

  Every random draw of the loot framework asks this module for its source: `rand(key)` returns a
  0-arity function giving floats in [0, 1). Without a seed it is `&:rand.uniform/0`, the process's
  own generator, and nothing changes in play. With a seed, it is a generator of its own, started
  from the seed and the key, so the same seed and key give the same draws in every run (and the
  process's own generator is not touched). The keys name what is drawn, never a unit id or a
  character id (those differ from run to run):

    * `{:kill, creature_id}`: the drops of a kill (`BezgelorWorld.Loot.Roller.roll/2`);
    * `{:own, creature_id, member_index}`: the item a veteran dungeon's boss gives a member of their own
      (`BezgelorWorld.Loot.Roller.own/3`; `member_index` as below);
    * `{:roll, creature_id, item_id, member_index}`: a member's need or greed value on a drop
      (`member_index` is the member's place in the party, ordered by unit id);
    * `{:decide, creature_id, item_id}`: the draw that breaks a tied roll;
    * `{:stats, creature_id, item_id}`: the number a dropped item's random stats follow from (`BezgelorDb.ItemNumber`;
      without a loot seed `BezgelorData.RandomStats.new_item/2` draws it);
    * `{:event_reward, public_event_id, class_id}` and `{:challenge_reward, challenge_id, class_id}`:
      the gear of a reward (`BezgelorWorld.PublicEvent.Rewards.loot/5`);
    * `{:event_decor, public_event_id, class_id}` and `{:challenge_decor, challenge_id, class_id}`:
      its housing decor (`BezgelorWorld.Loot.DecorFinds`).

  The seed can be set only in a build made with `MIX_ENV=test`, as `BezgelorCore.TimeScale` is:
  `@test_build` is evaluated when this module is compiled, and in every other build `seed/0` is nil
  and the application environment is not read. In a test build the seed is
  `config :bezgelor_world, :loot_seed` (unset by default), set by a test through `put!/1`.
  """

  @test_build Mix.env() == :test

  @doc "The seed in force: nil (off) unless a test build has set one."
  @spec seed() :: integer() | nil
  def seed do
    if @test_build, do: Application.get_env(:bezgelor_world, :loot_seed), else: nil
  end

  @doc """
  The random source for the draws named by `key`: `&:rand.uniform/0`, or, when a seed is set, a
  generator started from the seed and `key` (each call starts it again).
  """
  @spec rand(term()) :: (-> float())
  def rand(key) do
    case seed() do
      nil ->
        &:rand.uniform/0

      seed ->
        # A generator of its own (kept in the caller's process dictionary under the key), so the
        # process's own generator, used by everything else in a zone, is left as it was.
        slot = {__MODULE__, key}
        Process.put(slot, :rand.seed_s(:exsss, {seed, :erlang.phash2(key), 0x5EED}))

        fn ->
          {x, state} = :rand.uniform_s(Process.get(slot))
          Process.put(slot, state)
          x
        end
    end
  end

  @doc "Sets the seed (an integer). Test builds only: any other build raises."
  @spec put!(integer()) :: :ok
  def put!(seed) do
    unless @test_build, do: raise(ArgumentError, "the loot seed exists only in a test build")

    unless is_integer(seed),
      do: raise(ArgumentError, "a loot seed is an integer, got: #{inspect(seed)}")

    Application.put_env(:bezgelor_world, :loot_seed, seed)
  end

  @doc "Removes the seed: the draws are the process's own again."
  @spec clear() :: :ok
  def clear, do: Application.delete_env(:bezgelor_world, :loot_seed)
end
