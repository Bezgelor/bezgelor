defmodule BezgelorWorld.Zone.HousingBuffs do
  @moduledoc """
  The interior buffs and the rested bonus of a residence's zone instance
  (`Housing.Buffs` has the rules).

  A timer (`{:housing, :interior_tick}`, every 30 s; `config :bezgelor_world,
  :housing_buff_tick_ms`) looks at every player in the residence. A player whose
  position is inside the house (`Zone.HousingDoors.in_house?/2`: the client has the
  interior under the house, at the same x and z):

    * gets the spells of the residence's decor buffs (`spell4IdInteriorBuff`)
      cast on it as lasting passives, the way class passives are
      (`{:spec_auras, ...}`); a decor change puts the new set on and takes the
      old one off at the next tick; leaving the interior takes them off;
    * has its rested pool grow (`BezgelorProtocol.RestedXp.online_gain/3`) by
      the offline rate times `1 + bonus`, saved with the character; the
      client sees the pool at its next login (it has no live update message).

  The state is `state.housing.buffs`: guid => `%{spells, bonus, acc}` (`acc`
  the fraction of an XP point carried between ticks). Nothing runs in a zone
  without players; the timer is armed when one enters.
  """

  alias BezgelorProtocol.RestedXp
  alias BezgelorWorld.Housing.Buffs
  alias BezgelorWorld.Zone.{HousingDoors, HousingHooks, PendingSaves}

  require Logger

  @tick_ms 30_000
  @max_level 50

  @doc "A player entered the residence: make sure the tick runs."
  @spec entered(map()) :: map()
  def entered(%{housing: %{residence: _}} = state) do
    h = state.housing

    if Map.get(h, :tick) do
      state
    else
      %{state | housing: Map.merge(h, %{tick: Process.send_after(self(), {:housing, :interior_tick}, tick_ms()), buffs: Map.get(h, :buffs, %{})})}
    end
  end

  def entered(state), do: state

  @doc "A player left the zone: forget it (its auras go with its zone state)."
  @spec left(map(), non_neg_integer()) :: map()
  def left(%{housing: %{buffs: buffs} = h} = state, guid), do: %{state | housing: %{h | buffs: Map.delete(buffs, guid)}}
  def left(state, _guid), do: state

  @doc "The tick: buffs and rested experience, then the next tick while anyone is here."
  @spec tick(map()) :: map()
  def tick(%{housing: %{residence: r}} = state) do
    spells = r |> Buffs.interior_spells() |> Buffs.best()
    bonus = Buffs.rested_bonus(spells)
    seconds = Application.get_env(:bezgelor_world, :housing_rest_seconds_per_tick) || tick_ms() / 1000

    state =
      Enum.reduce(state.player_info, state, fn {guid, _info}, st ->
        case st.entities[guid] do
          %{position: position} -> player(st, guid, HousingDoors.in_house?(r, position), spells, bonus, seconds)
          _ -> st
        end
      end)

    tick =
      if map_size(state.player_info) > 0,
        do: Process.send_after(self(), {:housing, :interior_tick}, tick_ms()),
        else: nil

    put_in(state.housing[:tick], tick)
  end

  def tick(state), do: state

  # A player inside: the buffs it should have and rest; outside: none.
  defp player(state, guid, true, spells, bonus, seconds) do
    buffs = Map.get(state.housing, :buffs, %{})
    entry = Map.get(buffs, guid)
    had = if entry, do: entry.spells, else: []

    if spells != had do
      send(self(), {:spec_auras, guid, had -- spells, spells -- had})
      announce(state, guid, spells, bonus, entry == nil)
    end

    {acc, state} = rest(state, guid, (entry && entry.acc) || 0.0, bonus, seconds)
    put_in(state.housing[:buffs], Map.put(buffs, guid, %{spells: spells, bonus: bonus, acc: acc}))
  end

  defp player(state, guid, false, _spells, _bonus, _seconds) do
    buffs = Map.get(state.housing, :buffs, %{})

    case Map.get(buffs, guid) do
      nil ->
        state

      %{spells: had} ->
        if had != [], do: send(self(), {:spec_auras, guid, had, []})
        announce(state, guid, [], 0.0, false)
        put_in(state.housing[:buffs], Map.delete(buffs, guid))
    end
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
      new_pool = min(pool + RestedXp.allowed(whole, :housing, character), max(cap, pool))

      if new_pool != pool do
        character = Map.put(character, :rest_bonus_xp, new_pool)

        if is_integer(Map.get(character, :id)),
          do: BezgelorWorld.Quest.Store.impl().save_experience(character.id, Map.get(character, :total_xp) || 0, level, new_pool)

        :telemetry.execute([:bezgelor, :housing, :rested], %{xp: new_pool - pool}, %{bonus: bonus})
        {gain - whole, put_in(state.player_info[guid], %{info | character: character})}
      else
        # (Nothing whole yet, or a server module gave none of it: only the fraction is carried on.)
        {if(pool >= cap, do: 0.0, else: gain - whole), state}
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
        what = if spells == [], do: "left the interior", else: "interior buffs #{inspect(spells)} (rested bonus +#{Float.round(bonus, 2)})"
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
