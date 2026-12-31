defmodule BezgelorWorld.Scripts.ModelSkyplot do
  @moduledoc """
  Protostar's Model Skyplot in the New Player Experience (world 3460, "A Claim to Stake" 10525 Exile / 10526 Dominion):
  the clones the player talks to say a line about housing, and three of the four kinds show what they talk about.

  The objectives (TalkTo and TalkTo's target group) carry nothing but the count, and the clones' Creature2 rows have
  neither a gossip set nor an activate spell, so what a talk does was the server's:

    * **Lines**: LocalizedText 749805-749855, which no extracted table names. Which clone says which is read from their
      subject and their order (derived).
    * **Sky Specialist** and **Music Manager**: "NPEU - Part 4 - Housing - Skybox Change" (85631) and "Music Change"
      (85632), a visual of 30 s on the player.
    * **Decorations Expert**: each stands beside a "Decor Demo - Swaps Visuals" (73690). Six spells ("Housing Decor
      Statue Example - 1" to "Garden Arch Example - 6") disguise it as a piece of decor, one at each demo;
      the server sends a creature's new model itself (`:keep_display`). A talk has the piece appear in the housing
      editor's arrows, slide, turn, change its size, stand and dissolve (`decor_steps/0`), as retail recordings show.
    * **Landscape Architect** ("Summon Housing Plot"): each stands before a plot, a WorldSocket of the map with a plug on
      it. A talk takes the building away, an "Under Construction" frame (73435, 73437) builds itself up, and after
      `build_ms/0` another building stands there and the frame falls apart. Seen in retail recordings; the client's tables name no spell for it.

  A random line each time, one answer in `quiet_ms/0` for each clone, and which two buildings a
  plot goes between are designed
  (docs/design/designed-values.md, "New player experience and tutorials (NPE)").
  """
  use BezgelorWorld.Script, creature: [73_422, 73_662, 73_663, 73_664]

  alias BezgelorProtocol.Packets.World.{
    ServerSpellVisualEffectRemoveList,
    ServerSpellVisualListAdd
  }

  alias BezgelorWorld.Script.Context

  @architect 73_422
  @decorator 73_662
  @sky 73_663
  @music 73_664

  @lines %{
    @architect => [749_805, 749_806, 749_808, 749_810, 749_811, 749_816],
    @decorator => [749_851, 749_852, 749_853, 749_854, 749_855],
    @sky => [749_841, 749_842, 749_843, 749_844, 749_845],
    @music => [749_846, 749_847, 749_848, 749_849, 749_850]
  }

  @sky_change 85_631
  @music_change 85_632

  @decor_demo 73_690
  # The spell of each decor and the Creature2 its Disguise row (dataBits02) names.
  @decor %{
    85_662 => 73_710,
    85_672 => 73_711,
    85_673 => 73_712,
    86_878 => 74_820,
    86_879 => 74_821,
    86_880 => 74_822
  }
  # The decor of each demo, by where the demo stands (x, z). The two in the ruins are seen in retail recordings.
  @decor_places [
    {{1294.33, 337.61}, 85_662},
    {{1290.97, 354.96}, 85_672},
    {{1204.19, 231.08}, 85_673},
    {{1204.87, 213.48}, 86_878},
    {{1303.61, 107.33}, 86_879},
    {{1290.04, 101.97}, 86_880}
  ]
  # VisualEffect rows of Spell4VisualGroup 25043, which no spell or creature names: the rings and arrows of the housing
  # editor and the glow of the piece it holds.
  @editor [50_675, 50_676, 50_677, 50_678, 50_679, 50_680, 50_682, 50_683, 50_684, 50_716]
  @appears 40_903
  # "Smoke_SpawnIn", what each of the six pieces has attached (Creature2 spell4VisualGroupIdAttached 25035).
  @smoke 50_681
  @dissolves 40_904
  # "Housing Decor - Grow/Shrink/Scale": 1.5 times its size for 0.75 s, then 0.3 times for 0.75 s.
  @resize 86_866
  # What the server does to the piece, ms after the talk (a retail recording, frame by frame).
  @decor_steps [
    # (the client drops the effects on a unit whose model changes, and after a wait long enough to keep them the piece
    # is seen bare before it materialises: the empty demo is taken from view, and comes back as the piece with the
    # effects on it, its model never changed in view)
    {150, :dressed},
    {400, :appears},
    {900, :slides},
    {2_600, :turns},
    {4_400, :turns_back},
    {5_350, :resizes},
    {7_700, :placed},
    {9_600, :dissolves},
    # (the dissolve, VisualEffect 40904, runs 1.5 s)
    {11_000, :gone},
    # (the client takes a new model a frame or two after a new place and size, and a new model alone resets the size:
    # changed in view, the piece is seen to jump and to grow before it goes, so it is taken from view)
    {11_600, :put_back}
  ]
  # (to its own left or right as the piece faces: measured in the recording from the experts, the stone and the lamp)
  @slide_m 4.5
  @slide_ms 450
  # {degrees, ms}: past the middle, and back until it faces who talks.
  @turn {135, 1_600}
  @turn_back {-120, 900}
  @seen_m 100.0
  # An expert's own demo stands 4 to 7 units from them, the next expert's further off.
  @demo_range 10.0

  # The plots by the size of their socket: WorldSocket id => its middle (x, z).
  @plots %{
    {2, 1} => [
      {2420, {1248.0, 368.0}},
      {2421, {1248.0, 80.0}},
      {2424, {1344.0, 336.0}},
      {2425, {1344.0, 112.0}}
    ],
    {1, 2} => [{2408, {1200.0, 288.0}}, {2409, {1200.0, 160.0}}],
    {1, 1} => [{2422, {1392.0, 272.0}}]
  }
  # A socket of size 1 is one cell of the map's grid (the bounds of its WorldSocket row), in units.
  @cell 32.0
  # All of the plug: its ground, textures, zone bounds and props, as a housing plug is sent.
  @plug_flags 63
  # The plugs of each size made for this map: World rows that follow the map's own, which no HousingPlugItem names.
  # (3480 is left out: it has the props of 3477.)
  @buildings %{
    {2, 1} => [3469, 3470, 3473, 3474, 3475, 3476, 3477],
    {1, 2} => [3471, 3472],
    {1, 1} => [3478, 3479]
  }
  # The frame of each size and the way it faces. The capture has the frames of 2424 and 2422; the 1x2 is the 2x1 turned.
  @frames %{
    {2, 1} => {73_435, 1.5707965},
    {1, 2} => {73_435, 0.0},
    {1, 1} => {73_437, -3.1241398}
  }
  @frame_height -495.328
  # (SimpleCollidable, as in the capture)
  @frame_entity_type 32
  # A plot's middle is 21 to 22 units from its architect, the next plot's over 50.
  @plot_range 30.0
  @build_ms 6_000
  # The frame's Default_Death, its planks falling over, runs 3.3 s, and the client starts it again while the unit stands
  # (`BezgelorWorld.Scripts.HorizonTeleporter`, the same model).
  @collapse_ms 3_000

  @quiet_ms 3_000

  @doc "The lines of a clone, LocalizedText ids by Creature2 id."
  def lines, do: @lines

  @doc "The spells that disguise the decor demo, and the Creature2 each makes of it."
  def decor, do: @decor

  @doc "The plugs of each size of plot."
  def buildings, do: @buildings

  @doc "The sockets and middles of the plots of each size."
  def plots, do: @plots

  @doc "The spell of the decor a demo at `position` shows."
  def decor_at({x, _y, z}) do
    {_place, spell} =
      Enum.min_by(@decor_places, fn {{px, pz}, _} -> (px - x) ** 2 + (pz - z) ** 2 end)

    spell
  end

  @doc "The effects of the housing editor on a piece of decor."
  def editor, do: @editor

  @doc "The puff of smoke a piece of decor appears in."
  def smoke, do: @smoke

  @doc "What is done to the decor, and how many ms after the talk."
  def decor_steps, do: @decor_steps

  @doc "How long the frame stands before the next building does."
  def build_ms, do: @build_ms

  @doc "How long the frame takes to fall apart."
  def collapse_ms, do: @collapse_ms

  @doc "How long a clone that has answered stays quiet."
  def quiet_ms, do: @quiet_ms

  @impl true
  def on_add_to_map(ctx) do
    with %{creature_id: @architect} = architect <- Context.owner(ctx),
         %{} = plot <- plot(architect.position, ctx) do
      {[{:plug, plug(plot, hd(plot.buildings))}],
       %{quiet_until: Context.now(ctx), decor: nil, plot: plot}}
    else
      _ -> :ok
    end
  end

  @impl true
  def on_timer(:built, _data, ctx) do
    %{plot: %{buildings: [before, next]} = plot} = s = Context.state(ctx)

    {[{:plug, plug(plot, next)}, {:kill, {:spawned, :frame}}, {:timer, :cleared, @collapse_ms}],
     %{s | plot: %{plot | buildings: [next, before]}}}
  end

  def on_timer(:cleared, _data, ctx) do
    s = Context.state(ctx)
    {[{:despawn, {:spawned, :frame}}], put_in(s.plot.building?, false)}
  end

  def on_timer({:decor, step}, demo, ctx), do: decor(step, demo, ctx)
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_activate(player, %{creature_id: id} = unit, kind, ctx)
      when is_map_key(@lines, id) and kind in [:interact, :activate, :plain] do
    now = Context.now(ctx)
    s = Context.state(ctx) || %{quiet_until: now, decor: nil, plot: nil}

    if now >= s.quiet_until do
      {shown, s} = show(id, player, unit, s, ctx)

      {[{:say, :self, {:line, Enum.random(@lines[id])}} | shown],
       %{s | quiet_until: now + @quiet_ms}}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp show(@sky, player, _unit, s, _ctx),
    do: {[{:apply_aura, player.guid, @sky_change}], s}

  defp show(@music, player, _unit, s, _ctx),
    do: {[{:apply_aura, player.guid, @music_change}], s}

  defp show(@decorator, _player, unit, %{decor: nil} = s, ctx) do
    ctx
    |> Context.creatures(@decor_demo)
    |> Enum.filter(&(Context.distance(&1.position, unit.position) <= @demo_range))
    |> Enum.min_by(&Context.distance(&1.position, unit.position), fn -> nil end)
    |> case do
      nil ->
        {[], s}

      %{guid: guid, position: at, rotation: rotation} ->
        demo = %{
          guid: guid,
          at: at,
          look: ahead(at, rotation),
          aside: aside(rotation),
          spell: decor_at(at)
        }

        {for({ms, step} <- @decor_steps, do: {:timer, {:decor, step}, ms, demo}),
         %{s | decor: demo.spell}}
    end
  end

  # (Its decor is still being shown.)
  defp show(@decorator, _player, _unit, s, _ctx), do: {[], s}

  defp show(@architect, _player, _unit, %{plot: %{building?: false} = plot} = s, _ctx) do
    {frame, yaw} = @frames[plot.size]
    {x, z} = plot.middle

    {[
       {:unplug, plot.socket},
       {:spawn, frame, {x, @frame_height, z},
        %{tag: :frame, yaw: yaw, birth: true, keep_height: true, entity_type: @frame_entity_type}},
       {:timer, :built, @build_ms}
     ], %{s | plot: %{plot | building?: true}}}
  end

  # (No plot, or one still being built on.)
  defp show(@architect, _player, _unit, s, _ctx), do: {[], s}

  # The row of a building on a plot (`Zone.LiveEventPlugs`).
  defp plug(%{socket: socket, size: {w, d}, middle: {x, z}}, building) do
    {w, d} = {w * @cell / 2, d * @cell / 2}

    %{
      socket_id: socket,
      plug_id: building,
      flags: @plug_flags,
      area: {x - w, z - d, x + w, z + d}
    }
  end

  # The plot of an architect and the two buildings it goes between, the first one there from the start. The buildings of
  # a size are in an order of the instance's own, so no two plots start with the same one.
  defp plot({ax, _, az}, ctx) do
    {_world, instance} = Context.zone(ctx)

    near =
      for {size, plots} <- @plots,
          {{socket, {x, z} = middle}, n} <- Enum.with_index(plots),
          range = :math.sqrt((x - ax) ** 2 + (z - az) ** 2),
          range <= @plot_range,
          do: {range, size, socket, middle, n}

    with {_range, size, socket, middle, n} <- Enum.min(near, fn -> nil end) do
      order = Enum.sort_by(@buildings[size], &:erlang.phash2({instance, &1}))
      count = length(order)
      other = rem(n + div(count + 1, 2), count)

      %{
        socket: socket,
        size: size,
        middle: middle,
        buildings: [Enum.at(order, n), Enum.at(order, other)],
        building?: false
      }
    end
  end

  # The empty demo gets the look of the piece with nobody to see it.
  defp decor(:dressed, %{guid: guid, spell: spell}, _ctx),
    do: [
      {:hide_from, :players, guid},
      {:apply_aura, guid, spell},
      {:keep_display, guid, @decor[spell]}
    ]

  # The effects right after the unit itself, as with the lasting effects a creature is created with.
  defp decor(:appears, %{guid: guid} = demo, ctx),
    do: [{:show_to, :players, guid} | effects(ctx, demo, [@appears, @smoke | @editor])]

  defp decor(:slides, %{at: at, look: look, aside: aside} = demo, _ctx),
    do: [
      {:pose, demo.guid, [{0, at, look}, {@slide_ms, add(at, aside), add(look, aside)}], :still}
    ]

  defp decor(:turns, demo, _ctx), do: [turn(demo, @turn)]
  defp decor(:turns_back, demo, _ctx), do: [turn(demo, @turn_back)]
  defp decor(:resizes, demo, _ctx), do: [{:apply_aura, demo.guid, @resize}]
  defp decor(:placed, demo, ctx), do: effects_end(ctx, demo, @editor)
  defp decor(:dissolves, demo, ctx), do: effects(ctx, demo, [@dissolves])

  # Taken from everyone's view as it stands, then emptied and put back at its own place with nobody to see it.
  defp decor(:gone, %{guid: guid} = demo, _ctx),
    do: [
      {:hide_from, :players, guid},
      {:remove_aura, guid, demo.spell, :any},
      {:keep_display, guid, @decor_demo},
      {:pose, guid, [{0, demo.at, demo.look}], :still}
    ]

  # The empty demo, ready for the next talk.
  defp decor(:put_back, %{guid: guid} = demo, ctx) do
    {effects_end(ctx, demo, [@appears, @smoke, @dissolves | @editor]) ++
       [{:show_to, :players, guid}], %{Context.state(ctx) | decor: nil}}
  end

  defp effects(ctx, %{guid: guid} = demo, ids) do
    list = for id <- ids, do: %{effect_id: handle(guid, id), unit_id: guid, visual_effect_id: id}
    to_near(ctx, demo, %ServerSpellVisualListAdd{effects: list})
  end

  defp effects_end(ctx, %{guid: guid} = demo, ids),
    do:
      to_near(ctx, demo, %ServerSpellVisualEffectRemoveList{
        effect_ids: Enum.map(ids, &handle(guid, &1))
      })

  defp to_near(ctx, demo, packet),
    do:
      for(
        player <- Context.players_in_range(ctx, demo.at, @seen_m),
        do: {:packet, player.guid, packet}
      )

  defp handle(guid, id), do: :erlang.phash2({__MODULE__, guid, id}, 0x7FFFFFFE) + 1

  # A point in front of a unit that stands at `at`.
  defp ahead({x, y, z}, {yaw, _pitch, _roll}),
    do: {x - 5 * :math.sin(yaw), y, z - 5 * :math.cos(yaw)}

  # Along the piece's own sideways axis.
  defp aside({yaw, _pitch, _roll}),
    do: {@slide_m * :math.cos(yaw), 0.0, -@slide_m * :math.sin(yaw)}

  defp turn(demo, {degrees, ms}), do: {:turn, demo.guid, degrees * :math.pi() / 180, ms}

  defp add({x, y, z}, {dx, dy, dz}), do: {x + dx, y + dy, z + dz}
end
