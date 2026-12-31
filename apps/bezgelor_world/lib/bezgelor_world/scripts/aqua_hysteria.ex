defmodule BezgelorWorld.Scripts.AquaHysteria do
  @moduledoc """
  "Aqua Hysteria" (9374, Star-Comm Basin): what comes out of an Ikthian Vent (59001).

  The vent's activate spell (69530, "Q9374 - opening vent", 2 s) puts the Ikthian Geyser (59007, 30 s) on it and the
  Aquaplasm Sample (59003, 6 s) in the air over it (`BezgelorWorld.Spell.Summons`), and throws its opener up past the
  sample, which they take in the flight (`BezgelorWorld.Zone.PassThrough`). It names nothing of what a recording of the
  live game shows besides (https://www.youtube.com/watch?v=27IZASXYfq4&t=5080, ten openings):

    * the Caretaker calls at each opening (CommunicatorMessages 6898, which the client holds back for 2 s);
    * four openings let out three Enraged Purewater Monstrosities (59016, "You've angered Purewater Monstrosities!"), two
      an Enraged Water Elemental (59013, "You've awakened an ..."), and one nothing;
    * three threw out a Lopp Treasure Hunter (59531, 59532): it flies up through the geyser, over its top 3 s after the
      opening (69801, "Lopp Geyser Knockup", whose ForcedMove row is 2 to 5 m, 25 m high, in 5 s), and 7.2 s after the
      opening it says "Hmph No shinies here. All JUNK!" and leaves a Cold Pasta and 81, 94 and 97 copper.
      Some 2 s later it runs up to the player and past them;
    * the sample bursts as it is taken (VisualEffect 34393, its own Creature2ActionSet's, "Aquaplasm Despawn"), and
      Aquaplasm Cushion (69512) breaks the fall;
    * the used vent stays, without its prompt.

  Designed (docs/design/designed-values.md, "Ikthian Vents"): the shares, which are the ten openings'; that a vent is in
  use for the geyser's 30 s, for everybody; where the creatures stand and how long one nobody fights stays; the range of
  the copper; how far the Lopp runs. "This vent was at capacity!" (text 560876) was not seen and is not used.
  """
  use BezgelorWorld.Script, map: 2979

  alias BezgelorProtocol.Packets.World.{
    ServerSpellVisualListAdd,
    ServerStoryPanelCustomShow,
    ServerUnitInUse
  }

  alias BezgelorWorld.Script.Context

  @quest 9374
  @accepted 1
  @vent 59_001
  @sample 59_003
  @elemental 59_013
  @monstrosity 59_016
  @lopps [59_531, 59_532]

  @call 6_898
  @awakened 560_874
  @angered 560_875
  @no_shinies 567_800
  @cushion 69_512
  @knockup 69_801
  @burst 34_393
  @cold_pasta 81_916

  # The durationTime of the geyser's row in 69530.
  @in_use_ms 30_000
  @panel_ms 5_000
  # The sample's burst before it is gone.
  @burst_ms 1_000

  # The opener is down again 3.0 s after the opening (measured in the client), and the recording's fights begin there.
  # Sooner, a creature climbs after them to their height.
  @out_ms 3_200
  @foes_ms 60_000
  @beside 3.0

  # The Lopp: under the vent from the opening, so that it is there for the client as it is thrown.
  @under 3.0
  @flight %{ms: 5_000, height: 25.0}
  # In ms after the opening: thrown, its line and loot, off, gone.
  @thrown_ms 1_000
  @speaks_ms 7_200
  @runs_ms 9_500
  @gone_ms 12_500
  @copper 80..100
  @run_past 12.0
  @run_speed 7.0

  @doc "What an opening brings, by the shares of the recording. `random` is `fn n -> 1..n end` (`:rand.uniform/1`)."
  @spec outcome((pos_integer() -> pos_integer())) ::
          :lopp | :nothing | :elemental | :monstrosities
  def outcome(random \\ &:rand.uniform/1) do
    case random.(10) do
      n when n <= 3 -> :lopp
      4 -> :nothing
      n when n <= 6 -> :elemental
      _ -> :monstrosities
    end
  end

  # The state is the vents in use.
  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @vent, guid: unit} = vent, :activate, ctx) do
    in_use = Context.state(ctx)

    if Context.quest_state(ctx, player, @quest) == @accepted and not MapSet.member?(in_use, unit) do
      {[
         in_use(unit, true),
         {:timer, {:closes, unit}, @in_use_ms},
         {:talking_head, player, @call}
         | bring(outcome(), player, vent, ctx)
       ], MapSet.put(in_use, unit)}
    else
      :ok
    end
  end

  # Taken in the flight: it counted before this hook, and the zone would take it away at once.
  def on_activate(%{guid: player}, %{creature_id: @sample, guid: sample}, :touch, _ctx) do
    burst = %{effect_id: sample, unit_id: sample, visual_effect_id: @burst}

    [
      {:set_flags, sample, %{no_despawn_unit: true}},
      {:packet, :players, %ServerSpellVisualListAdd{effects: [burst]}},
      {:apply_aura, player, @cushion},
      {:timer, {:burst, sample}, @burst_ms}
    ]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @doc "Is a vent's press refused before its cast? While its geyser runs it answers nobody."
  def refuses_unit?(_player, unit, in_use), do: MapSet.member?(in_use, unit)

  @doc false
  def bring(:nothing, _player, _vent, _ctx), do: []
  def bring(:elemental, player, vent, _ctx), do: foes(@elemental, 1, @awakened, player, vent)
  def bring(:monstrosities, player, vent, _ctx), do: foes(@monstrosity, 3, @angered, player, vent)

  def bring(:lopp, player, %{guid: vent, position: {x, y, z}}, _ctx) do
    lopp = {:spawned, {:lopp, vent}}
    yaw = turn()
    by = 2.0 + 3.0 * :rand.uniform()
    to = {x - by * :math.sin(yaw), y, z - by * :math.cos(yaw)}

    [
      {:spawn, Enum.random(@lopps), {x, y - @under, z},
       %{tag: {:lopp, vent}, yaw: yaw, keep_height: true}},
      {:set_flags, lopp, %{passive: true, invulnerable: true, scripted_moves: [@knockup]}},
      {:timer, {:thrown, vent}, @thrown_ms, {player, to}}
    ]
  end

  # The tag and the timers carry the vent's unit id: who is still there from its last opening is one of them.
  defp foes(creature, count, text, player, %{guid: vent}) do
    tag = {:foes, vent}

    [
      {:packet, player, ServerStoryPanelCustomShow.new(:default, text, duration_ms: @panel_ms)},
      {:spawn, creature, {:around, vent, @beside, turn()},
       %{tag: tag, count: count, ground: true, birth: true}},
      {:set_flags, {:spawned, tag}, %{passive: true}},
      {:timer, {:out, vent}, @out_ms, player},
      {:timer, tag, @foes_ms}
    ]
  end

  @impl true
  def on_timer({:closes, vent}, _data, ctx),
    do: {[in_use(vent, false)], MapSet.delete(Context.state(ctx), vent)}

  def on_timer({:burst, sample}, _data, _ctx), do: [{:despawn, sample}]

  def on_timer({:out, vent}, player, _ctx) do
    foes = {:spawned, {:foes, vent}}
    [{:clear_flags, foes, [:passive]}, {:engage, foes, player}]
  end

  def on_timer({:foes, _vent} = tag, _data, ctx) do
    living =
      for guid <- Context.spawned(ctx, tag),
          %{alive?: true} = foe <- [Context.creature(ctx, guid)],
          do: foe

    {fighting, idle} = Enum.split_with(living, & &1.in_combat?)

    for(foe <- idle, do: {:despawn, foe.guid}) ++
      if(fighting == [], do: [], else: [{:timer, tag, @foes_ms}])
  end

  def on_timer({:thrown, vent}, {player, to}, _ctx) do
    lopp = {:spawned, {:lopp, vent}}

    [
      {:cast, lopp, @knockup, lopp},
      {:push, lopp, to, flight: @flight, ground: true},
      {:timer, {:speaks, vent}, @speaks_ms - @thrown_ms, player}
    ]
  end

  def on_timer({:speaks, vent}, player, _ctx) do
    lopp = {:spawned, {:lopp, vent}}

    [
      {:say, lopp, {:line, @no_shinies}},
      {:leave_loot, player, lopp, [{:item, @cold_pasta, 1}, {:credits, Enum.random(@copper)}]},
      {:timer, {:runs, vent}, @runs_ms - @speaks_ms, player}
    ]
  end

  def on_timer({:runs, vent}, player, ctx) do
    tag = {:lopp, vent}

    with [guid | _] <- Context.spawned(ctx, tag),
         %{position: from} <- Context.creature(ctx, guid) do
      to =
        case Context.player(ctx, player) do
          %{position: at} -> at
          _ -> from
        end

      [
        {:move_to, guid, past(from, to), @run_speed},
        {:timer, {:gone, vent}, @gone_ms - @runs_ms}
      ]
    else
      _ -> :ok
    end
  end

  def on_timer({:gone, vent}, _data, _ctx), do: [{:despawn, {:spawned, {:lopp, vent}}}]
  def on_timer(_name, _data, _ctx), do: :ok

  # The point `@run_past` beyond `to`, on the line from `from`.
  defp past({fx, _, fz} = from, {x, y, z} = to) do
    k = @run_past / max(Context.distance(from, to), 1.0)
    {x + (x - fx) * k, y, z + (z - fz) * k}
  end

  defp turn, do: :rand.uniform() * 2 * :math.pi()

  defp in_use(vent, used?),
    do: {:packet, :players, %ServerUnitInUse{unit_id: vent, in_use: used?}}
end
