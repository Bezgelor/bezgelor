defmodule BezgelorWorld.Scripts.BurningWaters do
  @moduledoc """
  Burning Waters (Quest2 7455 Exile, 7458 Dominion; Crimson Badlands, Bloodstone Coast; GitHub #3886): the player paints
  Palehusk Skiffs for an air strike with the Targeting Laser and disarms the booby-trapped corpses on the shore.

  The laser, its range, the strike's pictures and the 5 s until it lands are the client's (Spell4 39797, pressed on the
  step's own line), and so is the disarming (39706, the corpses' activate spell). Two parts are the server's:

    * `BurningWaters.Skiffs`: what is left of a skiff, and what its end pays;
    * `BurningWaters.Corpses`: the Bone Snare in some of the corpses.

  Retail as the recording https://www.youtube.com/watch?v=vJ6zW65HGVA (January 2015) shows it, from 20:10 to 25:10.
  docs/design/designed-values.md, "Burning Waters". Logs `[BurningWaters]`.
  """

  @doc "The two quests, with the index of the corpses' step and how many it asks for."
  @spec corpse_steps() :: %{pos_integer() => {non_neg_integer(), pos_integer()}}
  def corpse_steps, do: %{7455 => {1, 6}, 7458 => {1, 6}}
end

defmodule BezgelorWorld.Scripts.BurningWaters.Skiffs do
  @moduledoc """
  A Palehusk Skiff (Creature2 35981) breaks up where it floats. The recording shows its hull darken with the
  last explosion, stay whole and fade, gone a second later, and no loot and no experience for it over ten strikes, where the
  same player's other kills pay both.
  """
  use BezgelorWorld.Script, creature: [35_981]

  @impl true
  def on_load(_ctx), do: [{:set_flags, :self, %{no_loot: true, no_experience: true}}]

  @impl true
  # (at once: the client takes about a second to fade it, and a wreck that stays longer comes apart first)
  def on_death(_killer, _ctx), do: [{:clear_corpse, :self}]
end

defmodule BezgelorWorld.Scripts.BurningWaters.Corpses do
  @moduledoc """
  The Bone Snare (Creature2 36010) in some of the booby-trapped corpses (36526, 36557, 36558, 36559).

  The recording shows it at two of the ten corpses the player goes to. Nothing is seen of it before. As the player comes
  to the corpse they are held and the client's window "Rapidly tap key" opens; 0.15 s later a cage of bones comes up round
  them; the taps done, cage and corpse blow up together and the corpse counts. The Jabbithole archive saw the snare on 35
  of the 52 places of a corpse, never elsewhere.

  From the client's tables: the snare's spell is 39704 "burning waters - bone snare effect" (Disable and 4 % of the health
  a second, 10 s each). It opens no window itself, so the live server's script did; 63146 is a rapid-tap window of the
  client's without a text of its own, a picture or a place, and its one effect is the use of its target, so the corpse
  counts by the same rule as one that is disarmed. The explosion is that of the disarming (39706).

  Designed (docs/design/designed-values.md, "Burning Waters"): one corpse in five, drawn once for each player who comes to
  it on foot with the step still to do, and again when it has come back after its use; the reach; which window; and that a
  player who does not break out is let go after the spell's 10 s, with the corpse still to disarm.

  The hold is looked at every `look_ms/0`: when it is over for any reason (its time, a death, somebody's help, the player
  gone or beyond the window's range, the corpse taken away by another's disarming), the window closes and the cage goes.
  """
  use BezgelorWorld.Script, creature: [36_526, 36_557, 36_558, 36_559], range: 1.5

  require Logger

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.BurningWaters

  @one_in 5
  @snare 39_704
  @window 63_146
  # The window's range (Spell4 63146).
  @window_m 5.0
  # What the disarming (Spell4 39706) shows on the corpse: gibs, fire, sound. They are played alone: cast by the player it
  # has the client show its five seconds of disarming again, and cast by a unit it shows nothing.
  @blast [18_154, 18_157, 42_280]
  @cage 36_010

  # QuestState: accepted, with a step still to do.
  @accepted 1

  @look_ms 250
  # The snare's spell lands a moment after it is cast, and a hold that begins interrupts an open window: the window opens
  # once the player is held. One who is not by then (proof against it) goes on.
  @lands_ms 100
  @misses_ms 1_000
  # A window the client gave up is opened again, no sooner than this long after the last one was opened.
  @again_ms 1_000
  # How long the broken cage stays for its pieces to fly.
  @pieces_ms 1_500
  # How long the corpse stays after its explosion: the delay of the disarming's own DespawnUnit row.
  @gone_ms 100

  @doc "One corpse in how many has a snare."
  def one_in, do: @one_in

  @doc "How often a hold is looked at (ms)."
  def look_ms, do: @look_ms

  # `drawn`: who has had their draw at this corpse. `held`: player => when the snare went off,
  # and when their window was last opened (nil: not yet).
  @impl true
  def on_load(_ctx), do: {[], %{drawn: MapSet.new(), held: %{}}}

  @impl true
  def on_enter_range(%{guid: guid}, ctx) do
    state = Context.state(ctx)

    cond do
      guid in state.drawn or not catchable?(ctx, guid) -> :ok
      :rand.uniform(@one_in) == 1 -> spring(ctx, guid)
      true -> {[], %{state | drawn: MapSet.put(state.drawn, guid)}}
    end
  end

  @impl true
  def on_activate(%{guid: guid}, _corpse, _kind, ctx) do
    state = Context.state(ctx)
    used = %{drawn: MapSet.delete(state.drawn, guid), held: Map.delete(state.held, guid)}

    if is_map_key(state.held, guid),
      do: {break(ctx, guid), used},
      else: {[], used}
  end

  @impl true
  def on_timer({:look, guid}, _data, ctx) do
    state = Context.state(ctx)

    case state.held do
      %{^guid => hold} ->
        cond do
          held?(ctx, guid) ->
            {window, asked} = ask(ctx, guid, hold.asked)

            # The cage comes one look after the window. And the corpse is done with the snare's cast once it has landed: a
            # unit that casts is not taken away, and it is to go up with the cage.
            cage = if hold.asked, do: cage(ctx, guid), else: [{:stop_casting, :self}]

            {cage ++ window ++ [{:timer, {:look, guid}, @look_ms}],
             put_in(state.held[guid].asked, asked)}

          hold.asked == nil and Context.now(ctx) - hold.since < @misses_ms ->
            [{:timer, {:look, guid}, @lands_ms}]

          true ->
            {let_go(guid), %{state | held: Map.delete(state.held, guid)}}
        end

      _ ->
        :ok
    end
  end

  def on_timer({:pieces, guid}, _data, _ctx), do: [{:despawn, {:spawned, {:cage, guid}}}]
  def on_timer(:gone, _data, _ctx), do: [{:leave, :self}]
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_unload(ctx), do: Enum.flat_map(Map.keys(Context.state(ctx).held), &let_go/1)

  # On foot, alive, past the loading screen, with the corpse before them and the step still to do.
  defp catchable?(ctx, guid) do
    case Context.player(ctx, guid) do
      %{alive?: true, arriving?: false} ->
        corpse_before?(ctx, guid) and not is_map_key(Context.state(ctx).held, guid) and
          Context.mounted(ctx, guid) == nil and Context.riding(ctx, guid) == nil and
          step_open?(ctx, guid)

      _ ->
        false
    end
  end

  # The corpse is there, and has not counted for the player yet: a used one lies in their view a little longer.
  defp corpse_before?(ctx, guid) do
    case Context.owner(ctx) do
      %{alive?: true, guid: corpse} ->
        not Context.unseen?(ctx, guid, corpse) and
          not Context.quest_unit_counted?(ctx, guid, corpse)

      _ ->
        false
    end
  end

  defp step_open?(ctx, guid) do
    Enum.any?(BurningWaters.corpse_steps(), fn {quest, {index, count}} ->
      Context.quest_state(ctx, guid, quest) == @accepted and
        Enum.at(Context.quest_objectives(ctx, guid, quest) || [], index, count) < count
    end)
  end

  defp spring(ctx, guid) do
    state = Context.state(ctx)
    Logger.debug("[BurningWaters] a Bone Snare caught #{guid}")

    # (from the corpse: a hold a player puts on themselves is none)
    {[{:apply_aura, guid, @snare, :self}, {:timer, {:look, guid}, @lands_ms}],
     %{
       state
       | drawn: MapSet.put(state.drawn, guid),
         held: Map.put(state.held, guid, %{since: Context.now(ctx), asked: nil})
     }}
  end

  defp ask(ctx, guid, asked) do
    now = Context.now(ctx)

    if asked && (Context.interaction_open?(ctx, guid, @window) or now - asked < @again_ms),
      do: {[], asked},
      else: {[{:player_cast, guid, @window, Context.owner(ctx).guid}], now}
  end

  # Held, and able to get free: the client shuts the window of a corpse that is gone or out of the window's range, which a
  # sprinting player can overrun before their client knows of the hold.
  defp held?(ctx, guid) do
    with %{alive?: true, position: at} <- Context.player(ctx, guid),
         %{alive?: true, position: corpse} <- Context.owner(ctx) do
      Context.has_aura?(ctx, guid, @snare) and Context.distance(at, corpse) <= @window_m
    else
      _ -> false
    end
  end

  # The cage comes up where the player has come to a stop: a running client goes on until it knows that it is held.
  defp cage(ctx, guid) do
    tag = {:cage, guid}

    case {Context.spawned(ctx, tag), Context.player(ctx, guid)} do
      {[], %{position: position}} ->
        [
          # (`birth`: it grows out of the ground and closes over the player)
          {:spawn, @cage, position, tag: tag, ground: true, birth: true},
          {:set_flags, {:spawned, tag},
           %{
             passive: true,
             stationary: true,
             invulnerable: true,
             untargetable: true,
             no_loot: true,
             no_experience: true
           }}
        ]

      _ ->
        []
    end
  end

  # Cage and corpse blow up: the fire plays on the cage, which lies there for its pieces (on the corpse it would go with it),
  # and the corpse goes for everybody until it comes back, as the disarming's own DespawnUnit row takes it.
  defp break(ctx, guid) do
    cage = {:spawned, {:cage, guid}}

    [{:remove_aura, guid, @snare}] ++
      cage(ctx, guid) ++
      for(effect <- @blast, do: {:visual_effect, cage, effect}) ++
      [
        {:clear_flags, cage, [:invulnerable]},
        {:kill, cage},
        {:timer, :gone, @gone_ms},
        {:timer, {:pieces, guid}, @pieces_ms}
      ]
  end

  defp let_go(guid),
    do: [
      {:remove_aura, guid, @snare},
      {:stop_casting, guid, @window},
      {:despawn, {:spawned, {:cage, guid}}}
    ]
end
