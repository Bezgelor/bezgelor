defmodule BezgelorWorld.Zone.HousingBuffs do
  @moduledoc """
  The decor buffs and the rested bonus of a residence's zone instance
  (`Housing.Buffs` has the rules). Every player in the residence, in the house or
  outside on its plots:

    * has the spells of the residence's decor buffs (`spell4IdInteriorBuff`)
      cast on it as lasting passives, the way class passives are
      (`{:spec_auras, ...}`), when it arrives (`entered/2`); a decor change puts
      the new ones on and takes the old ones off at once (`decor_changed/1`);
    * has its rested pool grow (`BezgelorProtocol.RestedXp.online_gain/3`) by
      the offline rate times `1 + bonus`, saved with the character; the
      client sees the pool at its next login (it has no live update message).
      A timer does it (`{:housing, :interior_tick}`, every 30 s; `config
      :bezgelor_world, :housing_buff_tick_ms`).

  The state is `state.housing.buffs`: guid => `%{spells, bonus, acc}` (`acc`
  the fraction of an XP point carried between ticks). Nothing runs in a zone
  without players; the timer is armed when one enters.
  """

  alias BezgelorProtocol.RestedXp
  alias BezgelorWorld.Housing.Buffs
  alias BezgelorWorld.Zone.{HousingHooks, PendingSaves}

  require Logger

  @tick_ms 30_000
  @max_level 50

  @doc "Player `guid` entered the residence: the buffs of its decor go on, and the tick runs."
  @spec entered(map(), non_neg_integer()) :: map()
  def entered(%{housing: %{residence: r} = h} = state, guid) do
    tick = Map.get(h, :tick) || Process.send_after(self(), {:housing, :interior_tick}, tick_ms())
    {spells, bonus} = of(r)

    %{state | housing: Map.put(h, :tick, tick)}
    # (A client that comes back while its unit still stands here enters with none on.)
    |> left(guid)
    |> wear(guid, spells, bonus)
  end

  def entered(state, _guid), do: state

  @doc "The residence's decor changed: everybody here has the buffs of what is placed now."
  @spec decor_changed(map()) :: map()
  def decor_changed(%{housing: %{residence: r}} = state) do
    {spells, bonus} = of(r)
    Enum.reduce(Map.keys(state.player_info), state, &wear(&2, &1, spells, bonus))
  end

  def decor_changed(state), do: state

  @doc "A player left the zone: forget it (its auras go with its zone state)."
  @spec left(map(), non_neg_integer()) :: map()
  def left(%{housing: %{buffs: buffs} = h} = state, guid), do: %{state | housing: %{h | buffs: Map.delete(buffs, guid)}}
  def left(state, _guid), do: state

  @doc "The tick: buffs and rested experience, then the next tick while anyone is here."
  @spec tick(map()) :: map()
  def tick(%{housing: %{residence: r}} = state) do
    {spells, bonus} = of(r)
    seconds = Application.get_env(:bezgelor_world, :housing_rest_seconds_per_tick) || tick_ms() / 1000

    state =
      Enum.reduce(Map.keys(state.player_info), state, fn guid, st ->
        st |> wear(guid, spells, bonus) |> rest(guid, bonus, seconds)
      end)

    tick =
      if map_size(state.player_info) > 0,
        do: Process.send_after(self(), {:housing, :interior_tick}, tick_ms()),
        else: nil

    put_in(state.housing[:tick], tick)
  end

  def tick(state), do: state

  # The buffs of residence `r`'s decor and the rested bonus they add up to.
  defp of(r) do
    spells = r |> Buffs.interior_spells() |> Buffs.best()
    {spells, Buffs.rested_bonus(spells)}
  end

  # Player `guid` has these buffs of the decor and no others.
  defp wear(state, guid, spells, bonus) do
    buffs = Map.get(state.housing, :buffs, %{})
    entry = Map.get(buffs, guid)
    had = if entry, do: entry.spells, else: []

    if spells != had do
      send(self(), {:spec_auras, guid, had -- spells, spells -- had})
      announce(state, guid, spells, bonus, entry == nil)
    end

    entry = Map.merge(entry || %{acc: 0.0}, %{spells: spells, bonus: bonus})
    put_in(state.housing[:buffs], Map.put(buffs, guid, entry))
  end

  defp rest(state, guid, bonus, seconds) do
    {acc, state} = rest(state, guid, state.housing.buffs[guid].acc, bonus, seconds)
    put_in(state.housing.buffs[guid].acc, acc)
  end

  # Add the rested experience of this tick to the character's pool.
  # (Not while a hand-in of the player is being saved: it writes the experience too, and this pool would be read before
  # it. The next tick adds these seconds.)
  defp rest(state, guid, acc, bonus, seconds) do
    with false <- PendingSaves.saving?(state, guid),
         %{character: %{level: level} = character} = info when is_integer(level) and level < @max_level <- state.player_info[guid] do
      pool = Map.get(character, :rest_bonus_xp) || 0
      cap = RestedXp.cap(level)
      gain = acc + RestedXp.online_gain(level, seconds, bonus)
      whole = trunc(gain)
      new_pool = min(pool + whole, max(cap, pool))

      if new_pool != pool do
        character = Map.put(character, :rest_bonus_xp, new_pool)

        if is_integer(Map.get(character, :id)),
          do: BezgelorWorld.Quest.Store.impl().save_experience(character.id, Map.get(character, :total_xp) || 0, level, new_pool)

        :telemetry.execute([:bezgelor, :housing, :rested], %{xp: new_pool - pool}, %{bonus: bonus})
        {gain - whole, put_in(state.player_info[guid], %{info | character: character})}
      else
        {if(pool >= cap, do: 0.0, else: gain), state}
      end
    else
      true -> {acc + waited(state, guid, bonus, seconds), state}
      _ -> {acc, state}
    end
  end

  defp waited(state, guid, bonus, seconds) do
    case state.player_info[guid] do
      %{character: %{level: level}} when is_integer(level) and level < @max_level -> RestedXp.online_gain(level, seconds, bonus)
      _ -> 0.0
    end
  end

  defp announce(state, guid, spells, bonus, entered?) do
    case state.player_info[guid] do
      %{character: %{id: cid, name: name}} ->
        r = HousingHooks.residence(state)
        what = if spells == [], do: "no decor buffs", else: "decor buffs #{inspect(spells)} (rested bonus +#{Float.round(bonus, 2)})"
        Logger.info("[Housing] #{name} in residence #{r.id}: #{what}", character_id: cid, residence_id: r.id)

        Bezgelor.Events.emit(:housing_interior_buffs, %{
          character_id: cid,
          residence_id: r.id,
          spells: spells,
          rested_bonus: bonus,
          entered: spells != [] and entered?
        })

      _ ->
        :ok
    end
  end

  defp tick_ms, do: Application.get_env(:bezgelor_world, :housing_buff_tick_ms, @tick_ms)
end
