defmodule BezgelorWorld.Scripts.Housing.FloorPiano do
  @moduledoc """
  The Darkspur Floor Piano (HousingPlugItem 352, a 1x1 plot plug; GitHub #1020), a piano to walk on
  (text 407193). A finished plug stands its 13 keys (Creature2 42382), three Octave levers (42378) with an Octave Light (42398)
  each, Clear (42379), Record (42380), Play (42381) and the Speaker (42399)
  (`BezgelorWorld.Housing.Plugs.prop_units/2`). Research: `docs/research/2026-12-24-housing-scenery-plugs.md`.

  **From the client** (reference):

    * VisualEffects 20411 to 20447 are 37 notes, a semitone apart: three octaves and the C on top, which is one octave of
      13 keys for each of the three levers. No spell has them.
    * The keys' models are named for their place on a piano (left, centre, right and end), which says that the low C is the
      key at the far end of the cell and the high C the one at the near end. A key, a light and a lever have a still and a
      working state, a panel three states.
    * The levers and the panels are used from anywhere on the plot (Spell4 42771, 32 m).

  **Designed** (docs/design/designed-values.md, "Darkspur Floor Piano"): a key sounds when a player steps on it and again
  only after they have left it; the lever by the low C is the lowest octave, and a piano starts on the middle one; Record
  starts a new recording and ends it, which also ends by itself after 60 s or 200 notes; Play plays the recording back
  from its first note, keys and all, or stops; Clear forgets it. A piano keeps its
  recording while its plug stands and the residence runs. The notes are heard 45 m around.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorProtocol.Packets.World.ServerSpellVisualListAdd
  alias BezgelorWorld.Housing.Plugs
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @plug 352
  @lever 42_378
  @clear 42_379
  @record 42_380
  @play 42_381
  @key 42_382
  @light 42_398
  @speaker 42_399

  @first_note 20_411
  @octaves 3
  @first_octave 1

  @look_ms 100
  @idle_ms 1_000
  # The cell's reach around the speaker (m): who is within it plays, and who is within the second hears.
  @plot_reach 23.0
  @heard_m 45.0

  # The keyboard in the cell: the white keys' width and length, the black keys' over them, and the height of both.
  @white {2.87, -5.0, 3.4}
  @black {2.8, -5.2, 0.0}
  @key_top 1.6
  @key_low 0.6
  @key_high 1.2

  @record_ms 60_000
  @record_notes 200
  @tail_ms 1_000
  @press_ms 300

  # StandState State0 and State1.
  @still 3
  @working 4

  @doc "The panels' Creature2 ids, the lever's and the key's."
  def units,
    do: %{
      lever: @lever,
      clear: @clear,
      record: @record,
      play: @play,
      key: @key,
      light: @light,
      speaker: @speaker
    }

  @doc "The VisualEffect of the note `semitone` (0..12) over the C of `octave` (0..2)."
  @spec note(0..2, 0..12) :: pos_integer()
  def note(octave, semitone) when octave in 0..(@octaves - 1)//1 and semitone in 0..12,
    do: @first_note + 12 * octave + semitone

  @doc "The key (its semitone over the low C) under a player at `{x, y, z}` from the cell's centre and ground, or nil."
  @spec key_at({number(), number(), number()}) :: 0..12 | nil
  def key_at({x, y, z}) when y >= @key_top - @key_low and y <= @key_top + @key_high,
    do: key_at(x, z, false, @black) || key_at(x, z, true, @white)

  def key_at(_position), do: nil

  defp key_at(x, z, white?, {width, from, to}) do
    if x >= from and x <= to do
      Enum.find_value(Plugs.piano_keys(), fn {semitone, _prop, is_white?, {_x, at}} ->
        if is_white? == white? and abs(z - at) <= width / 2, do: semitone
      end)
    end
  end

  @doc "The octave (0..2) of the lever at `z` from the cell's centre: the lowest by the low C."
  @spec octave_at(number()) :: 0..2
  def octave_at(z) when z > 3.5, do: 0
  def octave_at(z) when z > -3.5, do: 1
  def octave_at(_z), do: 2

  @doc "How long a recording may last (ms), and how many notes it may have."
  def limits, do: {@record_ms, @record_notes}

  # -- the state ------------------------------------------------------------------------------------------

  # Speaker => its piano: `octave`, `on` (player => the key they stand on), `notes` (the recording, newest first:
  # `{ms from its start, VisualEffect}`), `recording` (when it started, nil: none runs) and `playing` (the number of the
  # playback that runs, nil: none).
  @impl true
  def on_load(_ctx), do: {[{:timer, :look, @look_ms}], %{}}

  defp new_piano, do: %{octave: @first_octave, on: %{}, notes: [], recording: nil, playing: nil}

  # -- the keys -------------------------------------------------------------------------------------------

  @impl true
  def on_timer(:look, _data, ctx) do
    pianos = Context.state(ctx) || %{}
    speakers = Context.creatures(ctx, @speaker)

    {actions, pianos} =
      Enum.reduce(speakers, {[], Map.take(pianos, Enum.map(speakers, & &1.guid))}, fn %{
                                                                                        guid: guid
                                                                                      } = speaker,
                                                                                      {acc,
                                                                                       pianos} ->
        {actions, piano} =
          case pianos do
            %{^guid => piano} -> look(ctx, speaker, piano)
            _ -> {show_octave(ctx, speaker, @first_octave), new_piano()}
          end

        {acc ++ actions, Map.put(pianos, guid, piano)}
      end)

    {actions ++ [{:timer, :look, if(speakers == [], do: @idle_ms, else: @look_ms)}], pianos}
  end

  # A note of a playback.
  def on_timer({:playback, guid, _n}, {run, note, semitone}, ctx) do
    with %{playing: ^run} <- (Context.state(ctx) || %{})[guid],
         %{} = speaker <- Context.creature(ctx, guid) do
      sound(ctx, speaker, note) ++ press(ctx, speaker, semitone)
    else
      _ -> :ok
    end
  end

  def on_timer({:playback_over, guid}, run, ctx) do
    pianos = Context.state(ctx) || %{}

    with %{playing: ^run} = piano <- pianos[guid],
         %{} = speaker <- Context.creature(ctx, guid) do
      {panel(ctx, speaker, @play, @still), Map.put(pianos, guid, %{piano | playing: nil})}
    else
      _ -> :ok
    end
  end

  # The end of a recording that nobody ended.
  def on_timer({:record_over, guid}, _data, ctx) do
    pianos = Context.state(ctx) || %{}

    with %{recording: at} = piano when is_integer(at) <- pianos[guid],
         %{} = speaker <- Context.creature(ctx, guid) do
      {panel(ctx, speaker, @record, @still), Map.put(pianos, guid, %{piano | recording: nil})}
    else
      _ -> :ok
    end
  end

  # A key let go, unless somebody stands on it.
  def on_timer({:release, guid, semitone}, _data, ctx) do
    with %{on: on} <- (Context.state(ctx) || %{})[guid],
         false <- semitone in Map.values(on),
         %{} = speaker <- Context.creature(ctx, guid) do
      key(ctx, speaker, semitone, @still)
    else
      _ -> :ok
    end
  end

  def on_timer({:panel_off, guid, creature_id}, _data, ctx) do
    case Context.creature(ctx, guid) do
      %{} = speaker -> panel(ctx, speaker, creature_id, @still)
      nil -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp look(ctx, speaker, piano) do
    on =
      for %{alive?: true} = p <- Context.players_in_range(ctx, speaker.position, @plot_reach),
          semitone = key_at(in_cell(speaker, p.position)),
          into: %{},
          do: {p.guid, semitone}

    pressed = for {player, semitone} <- on, piano.on[player] != semitone, uniq: true, do: semitone
    left = Enum.uniq(Map.values(piano.on)) -- Map.values(on)
    notes = for semitone <- pressed, do: {note(piano.octave, semitone), semitone}

    actions =
      Enum.flat_map(notes, fn {note, semitone} ->
        sound(ctx, speaker, note) ++ key(ctx, speaker, semitone, @working)
      end) ++ Enum.flat_map(left, &key(ctx, speaker, &1, @still))

    record(ctx, speaker, %{piano | on: on}, notes, actions)
  end

  defp record(_ctx, _speaker, %{recording: nil} = piano, _notes, actions), do: {actions, piano}

  defp record(ctx, speaker, %{recording: since} = piano, notes, actions) do
    at = Context.now(ctx) - since

    piano = %{
      piano
      | notes: Enum.map(notes, fn {note, key} -> {at, note, key} end) ++ piano.notes
    }

    if length(piano.notes) >= @record_notes,
      do: {actions ++ panel(ctx, speaker, @record, @still), %{piano | recording: nil}},
      else: {actions, piano}
  end

  # -- the levers and the panels ---------------------------------------------------------------------------

  @impl true
  def on_activate(_player, %{creature_id: id} = unit, kind, ctx)
      when id in [@lever, @clear, @record, @play] and kind in [:activate, :plain] do
    pianos = Context.state(ctx) || %{}

    with %{guid: guid} = speaker <- PlugUnits.nearest(ctx, @speaker, unit.position, @plot_reach),
         %{} = piano <- pianos[guid] do
      {actions, piano} = used(id, ctx, speaker, piano, unit)
      {actions, Map.put(pianos, guid, piano)}
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp used(@lever, ctx, speaker, piano, unit) do
    octave = speaker |> in_cell(unit.position) |> elem(2) |> octave_at()
    {show_octave(ctx, speaker, octave), %{piano | octave: octave}}
  end

  defp used(@record, ctx, %{guid: guid} = speaker, %{recording: nil} = piano, _unit) do
    {stop, piano} = stop_playing(ctx, speaker, piano)

    {stop ++
       panel(ctx, speaker, @record, @working) ++ [{:timer, {:record_over, guid}, @record_ms}],
     %{piano | recording: Context.now(ctx), notes: []}}
  end

  defp used(@record, ctx, speaker, piano, _unit), do: stop_recording(ctx, speaker, piano)

  defp used(@play, ctx, speaker, %{playing: run} = piano, _unit) when run != nil,
    do: stop_playing(ctx, speaker, piano)

  defp used(@play, ctx, %{guid: guid} = speaker, piano, _unit) do
    {stop, piano} = stop_recording(ctx, speaker, piano)

    case Enum.reverse(piano.notes) do
      [] ->
        {stop, piano}

      [{first, _, _} | _] = notes ->
        run = System.unique_integer([:positive])
        {last, _, _} = List.last(notes)

        timers =
          for {{at, note, key}, n} <- Enum.with_index(notes),
              do: {:timer, {:playback, guid, n}, at - first + 1, {run, note, key}}

        {stop ++
           panel(ctx, speaker, @play, @working) ++
           timers ++ [{:timer, {:playback_over, guid}, last - first + @tail_ms, run}],
         %{piano | playing: run}}
    end
  end

  defp used(@clear, ctx, %{guid: guid} = speaker, piano, _unit) do
    {recording, piano} = stop_recording(ctx, speaker, piano)
    {playing, piano} = stop_playing(ctx, speaker, piano)

    {recording ++
       playing ++
       panel(ctx, speaker, @clear, @working) ++ [{:timer, {:panel_off, guid, @clear}, @tail_ms}],
     %{piano | notes: []}}
  end

  defp stop_recording(_ctx, _speaker, %{recording: nil} = piano), do: {[], piano}

  defp stop_recording(ctx, %{guid: guid} = speaker, piano),
    do:
      {panel(ctx, speaker, @record, @still) ++ [{:cancel_timer, {:record_over, guid}}],
       %{piano | recording: nil}}

  defp stop_playing(_ctx, _speaker, %{playing: nil} = piano), do: {[], piano}

  defp stop_playing(ctx, %{guid: guid} = speaker, piano),
    do:
      {panel(ctx, speaker, @play, @still) ++ [{:cancel_timer, {:playback_over, guid}}],
       %{piano | playing: nil}}

  # -- what is seen and heard -------------------------------------------------------------------------------

  defp sound(ctx, %{guid: guid, position: at}, note) do
    effect = %{
      effect_id: Bitwise.band(System.unique_integer([:positive]), 0xFFFFFFFF),
      unit_id: guid,
      visual_effect_id: note
    }

    for %{guid: player} <- Context.players_in_range(ctx, at, @heard_m),
        do: {:packet, player, %ServerSpellVisualListAdd{effects: [effect]}}
  end

  defp press(ctx, %{guid: guid} = speaker, semitone),
    do:
      key(ctx, speaker, semitone, @working) ++
        [{:timer, {:release, guid, semitone}, @press_ms}]

  defp key(ctx, speaker, semitone, stand_state) do
    {_, _, _, {x, z}} = Enum.at(Plugs.piano_keys(), semitone)
    unit_state(ctx, speaker, @key, {x, 1.0, z}, stand_state)
  end

  defp panel(ctx, speaker, creature_id, stand_state) do
    for %{guid: guid} <- of_piano(ctx, speaker, creature_id),
        do: {:keep_stand_state, guid, stand_state}
  end

  defp show_octave(ctx, speaker, octave) do
    for id <- [@light, @lever], unit <- of_piano(ctx, speaker, id) do
      lit? = speaker |> in_cell(unit.position) |> elem(2) |> octave_at() == octave
      {:keep_stand_state, unit.guid, if(lit?, do: @working, else: @still)}
    end
  end

  defp unit_state(ctx, speaker, creature_id, offset, stand_state) do
    at = PlugUnits.place(speaker, @plug, :piano_speaker, offset)

    case PlugUnits.nearest(ctx, creature_id, at, 1.0) do
      %{guid: guid} -> [{:keep_stand_state, guid, stand_state}]
      nil -> []
    end
  end

  defp of_piano(ctx, speaker, creature_id) do
    for %{position: at} = unit <- Context.creatures(ctx, creature_id),
        Context.distance(at, speaker.position) <= @plot_reach,
        do: unit
  end

  # A position in the zone, from the centre and the ground of the piano's cell.
  defp in_cell(speaker, {x, y, z}) do
    {cx, cy, cz} = PlugUnits.place(speaker, @plug, :piano_speaker, {0.0, 0.0, 0.0})
    {x - cx, y - cy, z - cz}
  end
end
