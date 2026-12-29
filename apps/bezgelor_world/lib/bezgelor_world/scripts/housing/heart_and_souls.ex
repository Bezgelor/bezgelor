defmodule BezgelorWorld.Scripts.Housing.HeartAndSouls do
  @moduledoc """
  Heart and Souls (challenge 742), the challenge of the Spooky Graveyard (plug 348): "Help the
  restless souls dig for their lost possessions", 8 in 5:00. The crypt's Call to the Spirits!
  (Creature2 46384) and four gravestones stand on the plot by `BezgelorWorld.Housing.PlugChallenges`;
  this module is the crypt's script, which keeps each player's run.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: five recordings, and the
  client tables):

    * the crypt's use ("Calling the Spirits", 2 s) starts the challenge, and the Datachron says
      "Wake a restless soul from their gravestone ..." (text 428318);
    * a gravestone's use ("Waking Restless Spirits", 2 s) wakes one restless spirit, which appears at
      the gravestone a moment later, asks for what it lost and follows the player; one spirit at a
      time, of four kinds (a girl who wants her plushie, a boy his bones, an Aurin her letter, a
      Cassian his pistols), never the same kind twice in a row; the gravestones glow while one can be
      woken (the client's prerequisite on them: the player is under "Grave Activate Tag", Spell4
      55714) and the patches of Loosely Packed Dirt (46370 to 46373) while a spirit is out ("Dirt
      Activate Tag", 55716);
    * digging a patch (a rapid-tap minigame, Spell4 45245) brings up a lost item, which floats over
      the patch, or a hostile Lost Soul (a Lost Draken 46655 or a Lost Granok 46376, one race for a
      whole run); the spirit turns a wrong item down with its own line for it, thanks the player for
      the right one, or cries out at the Lost Soul; killing the Lost Soul earns the thanks too;
    * each thanks counts one; the spirit is wrapped in light for a few seconds and gone, and the
      gravestones glow again.

  Designed (docs/design/designed-values.md, "Housing plug challenges"): where the patches lie
  (`digs/0`, `dig_count/0` of them while a spirit is out), what a dig brings up (`outcome/3`), how
  long an item floats (`HeartAndSoulsItem`), the Lost Soul's level (the player's, within its row's
  6 to 50), the spirit's fade (`fade_ms/0`) and the Cassian's second line (`cassian_extra/0`).

  Logs `[HeartAndSouls]`.
  """
  use BezgelorWorld.Script, creature: [46_384], name: "CallToTheSpirits"

  require Logger

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context

  @challenge 742
  @plug 348
  @crypt 46_384
  @gravestones [46_349, 46_361, 46_501, 46_503]
  @dirt [46_370, 46_371, 46_372, 46_373]
  @grave_tag 55_714
  @dirt_tag 55_716
  @start_line 428_318
  @datachron 23

  @bones 46_337
  @plushie 46_338
  @letter 46_339
  @pistols 46_340
  @items [@bones, @plushie, @letter, @pistols]

  @girl 46_374
  @boy 46_380
  @aurin 46_379
  @cassian 46_375

  @draken 46_655
  @granok 46_376

  # Each spirit: the item it wants, its requests, its thanks, its line for each wrong item and its
  # cry at a Lost Soul (LocalizedText ids; which line is whose and for which item: the recordings'
  # chat, and the Aurin's line for the plushie by its words, "My daughter had a toy like this").
  @spirits %{
    @girl => %{
      wants: @plushie,
      requests: [428_286, 428_285, 428_287],
      thanks: 428_310,
      refusals: %{@letter => 428_299, @bones => 428_309, @pistols => 428_308},
      cry: 428_321
    },
    @boy => %{
      wants: @bones,
      requests: [428_284, 428_283, 428_282],
      thanks: 428_302,
      refusals: %{@plushie => 428_304, @letter => 428_301, @pistols => 428_303},
      cry: 428_319
    },
    @aurin => %{
      wants: @letter,
      requests: [428_279, 428_281, 428_280],
      thanks: 428_298,
      refusals: %{@bones => 428_305, @pistols => 428_306, @plushie => 428_307},
      cry: 428_322
    },
    @cassian => %{
      wants: @pistols,
      requests: [428_289, 428_288, 428_290],
      thanks: 428_314,
      refusals: %{@plushie => 428_316, @bones => 428_315, @letter => 428_300},
      cry: 428_320
    }
  }

  # The Lost Souls' barks as they come up (the recordings' chat).
  @barks %{
    @draken => [428_291, 428_292, 428_293, 428_294],
    @granok => [429_049, 429_050, 429_051, 429_052]
  }

  @cassian_extra 517_687

  # The patches of Loosely Packed Dirt: offsets from the Spooky Graveyard cell's centre and ground
  # (world 1965), on open ground among the graves, at least 2 m from any prop, the terrain's height
  # at each. Guess: the recordings show yellow-orange patches spread over the plot, five or six in
  # view at once; no source gives their places.
  @digs [
    {4.5, -0.06, -12.0},
    {5.5, -0.28, -2.0},
    {-6.0, -0.25, -4.0},
    {0.0, -1.0, 4.0},
    {6.0, -0.69, 9.0},
    {-8.0, 0.0, 6.0},
    {3.5, -1.03, 12.0},
    {8.5, 0.09, -16.0}
  ]

  @doc "Challenge 742."
  def challenge, do: @challenge

  @doc "The crypt's Call to the Spirits! (46384), the gravestones and the patches of dirt (Creature2 ids)."
  def crypt, do: @crypt
  def gravestones, do: @gravestones
  def dirt, do: @dirt

  @doc "Spell4 55714 (Grave Activate Tag) and 55716 (Dirt Activate Tag): the client's use gates."
  def grave_tag, do: @grave_tag
  def dirt_tag, do: @dirt_tag

  @doc "The lost items: Decrepit Bones, Forgotten Plushie, Sorrowful Letter, Aged Dominion Pistols."
  def items, do: @items

  @doc "The spirits: `%{creature_id => %{wants, requests, thanks, refusals, cry}}` (text ids)."
  def spirits, do: @spirits

  @doc "The Lost Souls (Lost Draken, Lost Granok) and their barks."
  def lost_souls, do: Map.keys(@barks)
  def barks, do: @barks

  @doc "The Cassian's second line after a thanks, \"Wait, what? I don't deserve this!\" (517687), and how often (recordings: 4 of about 9)."
  def cassian_extra, do: {@cassian_extra, 0.4}

  @doc "How long after its thanks the Cassian says it (ms; recordings: about 4 s)."
  def cassian_extra_ms, do: 4_000

  @doc "The patches' places: offsets from the cell's centre and ground."
  def digs, do: @digs

  @doc "How many patches lie out while a spirit is out."
  def dig_count, do: 6

  @doc "How long after a gravestone's use its spirit appears (ms; a recording: 1 to 1.5 s)."
  def rise_ms, do: 1_200

  @doc "How long a spirit that crossed over stays, in its light (ms; recordings: 6 to 7 s)."
  def fade_ms, do: 6_000

  @doc "The most wrong items a spirit is shown before the right one or a Lost Soul."
  def max_wrong, do: 2

  @doc """
  The chance that a dig brings up a wrong item while the spirit has been shown fewer than
  `max_wrong/0`, and the share of the Lost Soul in what comes after (the rest: the right item).
  Derived from the recordings: 49 digs for 32 spirits over four runs (about 0.55 wrong items a
  spirit), and 8 Lost Souls among the 32 ends.
  """
  def wrong_chance, do: 0.4
  def hostile_share, do: 0.25

  @doc "The Lost Souls' level range (their Creature2 rows): the player's level is held within it."
  def soul_levels, do: 6..50

  @doc "How far behind the player a spirit follows (m), and how fast (m/s)."
  def follow_m, do: 2.5
  def follow_speed, do: 8.0

  @doc "How often the crypt looks at the runs (ms)."
  def watch_ms, do: 500

  @doc """
  The next spirit's kind: any of the four but the last one (recordings: 28 changes of spirit over
  four runs, never the same kind twice in a row).
  """
  @spec next_kind(non_neg_integer() | nil) :: non_neg_integer()
  def next_kind(last), do: @spirits |> Map.keys() |> Enum.reject(&(&1 == last)) |> Enum.random()

  @doc """
  What a dig brings up for a spirit of `kind` that was shown the wrong items `wrong`: `{:wrong,
  item}` (one it was not shown yet), `:right` or `:hostile`. `roll` is two numbers in 0..1.
  """
  @spec outcome(non_neg_integer(), [non_neg_integer()], {float(), float()}) ::
          {:wrong, non_neg_integer()} | :right | :hostile
  def outcome(kind, wrong, {roll1, roll2}) do
    wants = @spirits[kind].wants
    others = @items -- [wants | wrong]

    cond do
      length(wrong) < max_wrong() and others != [] and roll1 < wrong_chance() ->
        {:wrong, Enum.at(others, trunc(roll2 * length(others)) |> min(length(others) - 1))}

      roll2 < hostile_share() ->
        :hostile

      true ->
        :right
    end
  end

  @doc "A level held within a range."
  def level_in(level, first..last//_) when is_integer(level), do: level |> max(first) |> min(last)
  def level_in(_level, first.._//_), do: first

  # -- hooks ----------------------------------------------------------------------------

  @impl true
  def on_load(ctx) do
    if (Context.spawn_data(ctx) || %{})[:plug] == @plug do
      {[
         {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
         {:auto_attack, :self, false},
         {:timer, :watch, watch_ms()}
       ], %{runs: %{}}}
    else
      {[], %{runs: %{}}}
    end
  end

  @impl true
  def on_unload(ctx) do
    ctx
    |> Context.state()
    |> Map.get(:runs, %{})
    |> Enum.flat_map(fn {p, run} -> clean(p, run, true) end)
  end

  # "Call to the Spirits!": the challenge starts for a player who does not run it.
  @impl true
  def on_activate(%{guid: player}, _unit, kind, ctx) when kind in [:activate, :plain] do
    if Context.challenge(ctx, player, @challenge) == nil and
         not Map.has_key?(Context.state(ctx).runs, player),
       do: [{:challenge, player, :start, @challenge}, {:timer, {:started, player}, 0}],
       else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:started, player}, _data, ctx) do
    s = Context.state(ctx)

    if Context.challenge(ctx, player, @challenge) != nil do
      # (a run that ended since the last look)
      old = if run = s.runs[player], do: clean(player, run, true), else: []
      Logger.debug("[HeartAndSouls] #{player} called the spirits on plot #{inspect(plot(ctx))}")

      run = %{
        n: 0,
        kind: nil,
        last: nil,
        phase: :grave,
        wrong: [],
        race: Enum.random(lost_souls())
      }

      {old ++
         [{:apply_aura, player, @grave_tag} | datachron(player, @start_line, ctx.owner)],
       put_run(s, player, run)}
    else
      :ok
    end
  end

  # The woken spirit appears at its gravestone, asks, and the patches lie out: for this player alone, as the eight
  # places are the same for everybody who runs the challenge here.
  def on_timer({:rise, player}, at, ctx) do
    s = Context.state(ctx)

    case {s.runs[player], area(ctx)} do
      {%{phase: :waking} = run, %{} = area} ->
        tag = {:spirit, player, run.n}
        data = Map.take(Context.spawn_data(ctx) || %{}, [:plot, :plug, :area])

        dirt =
          @digs
          |> Enum.shuffle()
          |> Enum.take(dig_count())
          |> Enum.with_index()
          |> Enum.map(fn {offset, i} ->
            {:spawn, Enum.at(@dirt, rem(i, length(@dirt))), PlugChallenges.place(offset, area),
             keep_height: true, tag: {:dirt, player, run.n}, only_for: player, script_data: data}
          end)

        {[
           {:spawn, run.kind, at, keep_height: true, tag: tag, script_data: data},
           {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true}},
           {:auto_attack, {:spawned, tag}, false},
           {:say, {:spawned, tag}, {:text_id, Enum.random(@spirits[run.kind].requests)}},
           {:apply_aura, player, @dirt_tag}
         ] ++ dirt, put_run(s, player, %{run | phase: :out})}

      _ ->
        :ok
    end
  end

  def on_timer({:fade, player, n}, _data, _ctx),
    do: [{:despawn, {:spawned, {:spirit, player, n}}}]

  def on_timer({:extra, player, n}, _data, ctx) do
    case Context.state(ctx).runs[player] do
      %{n: ^n} -> [{:say, {:spawned, {:spirit, player, n}}, {:text_id, @cassian_extra}}]
      _ -> :ok
    end
  end

  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)

    {actions, runs} =
      Enum.reduce(s.runs, {[], s.runs}, fn {p, run}, {actions, runs} ->
        if Context.challenge(ctx, p, @challenge) == nil do
          Logger.debug("[HeartAndSouls] #{p}'s run ended")
          {actions ++ clean(p, run, false), Map.delete(runs, p)}
        else
          {actions ++ follow(ctx, p, run), runs}
        end
      end)

    {actions ++ [{:timer, :watch, watch_ms()}], %{s | runs: runs}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Started without the crypt (the client's Start or Retry, a share): as its use does.
  @impl true
  def on_signal(:challenge_started, %{player: player, challenge: @challenge}, _ctx),
    do: [{:timer, {:started, player}, 0}]

  # A gravestone was used (`HeartAndSoulsGrave`): its spirit wakes, unless one is out.
  def on_signal(:wake, %{player: player, plot: plot, at: at}, ctx) do
    s = Context.state(ctx)
    own = plot(ctx)

    case s.runs[player] do
      %{phase: :grave} = run when plot == own ->
        kind = next_kind(run.last)
        n = run.n + 1
        Logger.debug("[HeartAndSouls] #{player} woke spirit #{n} (#{kind})")

        {[{:remove_aura, player, @grave_tag}, {:timer, {:rise, player}, rise_ms(), at}],
         put_run(s, player, %{run | n: n, kind: kind, phase: :waking, wrong: []})}

      _ ->
        :ok
    end
  end

  # A patch was dug (`HeartAndSoulsDirt`): an item comes up, or a Lost Soul.
  def on_signal(:dug, %{player: player, plot: plot, at: {x, y, z} = at, dirt: dirt}, ctx) do
    s = Context.state(ctx)
    own = plot(ctx)

    case s.runs[player] do
      %{phase: :out} = run when plot == own ->
        spirit = {:spawned, {:spirit, player, run.n}}
        data = Map.take(Context.spawn_data(ctx) || %{}, [:plot, :plug, :area])

        item = fn id ->
          {:spawn, id, {x, y + 1.0, z},
           keep_height: true, tag: {:item, player}, script_data: data}
        end

        case outcome(run.kind, run.wrong, {:rand.uniform(), :rand.uniform()}) do
          {:wrong, id} ->
            {[
               {:despawn, dirt},
               item.(id),
               {:say, spirit, {:text_id, @spirits[run.kind].refusals[id]}}
             ], put_run(s, player, %{run | wrong: run.wrong ++ [id]})}

          :right ->
            {actions, run} = cross(player, run)

            {[{:despawn, dirt}, item.(@spirits[run.last].wants) | actions],
             put_run(s, player, run)}

          :hostile ->
            tag = {:hostile, player, run.n}

            level =
              level_in(with(%{level: l} <- Context.player(ctx, player), do: l), soul_levels())

            {[
               {:despawn, dirt},
               {:spawn, run.race, at,
                keep_height: true,
                level: level,
                aggro: true,
                tag: tag,
                script_data: Map.put(data, :player, player)},
               {:say, {:spawned, tag}, {:text_id, Enum.random(@barks[run.race])}},
               {:say, spirit, {:text_id, @spirits[run.kind].cry}}
             ], put_run(s, player, %{run | phase: :fight})}
        end

      _ ->
        :ok
    end
  end

  # The Lost Soul fell (`HeartAndSoulsLostSoul`): the spirit is at peace.
  def on_signal(:laid_to_rest, %{player: player, plot: plot}, ctx) do
    s = Context.state(ctx)
    own = plot(ctx)

    case s.runs[player] do
      %{phase: :fight} = run when plot == own ->
        {actions, run} = cross(player, run)
        {actions, put_run(s, player, run)}

      _ ->
        :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # The thanks: it counts, the spirit fades, the patches go and the gravestones can be woken again.
  defp cross(player, run) do
    spirit = {:spawned, {:spirit, player, run.n}}
    {_line, extra_chance} = cassian_extra()

    extra =
      if run.kind == @cassian and :rand.uniform() < extra_chance,
        do: [{:timer, {:extra, player, run.n}, cassian_extra_ms()}],
        else: []

    Logger.debug("[HeartAndSouls] #{player}'s spirit #{run.n} crosses over")

    {[
       {:say, spirit, {:text_id, @spirits[run.kind].thanks}},
       {:challenge, player, {:advance, 1}, @challenge},
       {:despawn, {:spawned, {:dirt, player, run.n}}},
       {:stop, spirit},
       {:timer, {:fade, player, run.n}, fade_ms()},
       {:remove_aura, player, @dirt_tag},
       {:apply_aura, player, @grave_tag}
     ] ++ extra, %{run | phase: :grave, last: run.kind, kind: nil, wrong: []}}
  end

  # The spirit out follows its player.
  defp follow(ctx, player, %{phase: phase, n: n}) when phase in [:out, :fight] do
    with [guid | _] <- Context.spawned(ctx, {:spirit, player, n}),
         %{position: at} <- Context.creature(ctx, guid),
         %{position: to, alive?: true} <- Context.player(ctx, player),
         {_, _, _} = point <- follow_point(to, at) do
      [{:move_to, guid, point, follow_speed()}]
    else
      _ -> []
    end
  end

  defp follow(_ctx, _player, _run), do: []

  @doc "Where a spirit at `spirit` goes to follow a player at `player`, or nil when it is near enough."
  def follow_point({px, py, pz}, {sx, _sy, sz}) do
    d = :math.sqrt((sx - px) ** 2 + (sz - pz) ** 2)

    if d <= follow_m() + 0.5 do
      nil
    else
      k = follow_m() / d
      {px + (sx - px) * k, py / 1, pz + (sz - pz) * k}
    end
  end

  # A run that ended: its units go (a spirit that crossed over fades on its own) and the tags come off.
  defp clean(player, run, all?) do
    spirit =
      if all? or run.phase != :grave,
        do: [{:despawn, {:spawned, {:spirit, player, run.n}}}],
        else: []

    spirit ++
      [
        {:despawn, {:spawned, {:dirt, player, run.n}}},
        {:despawn, {:spawned, {:hostile, player, run.n}}},
        {:despawn, {:spawned, {:item, player}}},
        {:remove_aura, player, @grave_tag},
        {:remove_aura, player, @dirt_tag}
      ]
  end

  defp datachron(player, text_id, unit) do
    case BezgelorData.get_text(text_id) do
      {:ok, text} ->
        [{:packet, player, %ServerChat{channel_type: @datachron, text: text, unit_id: unit || 0}}]

      :error ->
        []
    end
  end

  defp put_run(s, player, run), do: %{s | runs: Map.put(s.runs, player, run)}

  defp area(ctx), do: (Context.spawn_data(ctx) || %{})[:area]

  @doc false
  def plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end

defmodule BezgelorWorld.Scripts.Housing.HeartAndSoulsGrave do
  @moduledoc """
  The Spooky Graveyard's gravestones (Grimy 46349, Opulent 46361, Plain 46501, Imposing 46503):
  "Waking Restless Spirits" tells the crypt (`BezgelorWorld.Scripts.Housing.HeartAndSouls`), which
  wakes a spirit at the gravestone for a player who runs Heart and Souls and has none out.
  """
  use BezgelorWorld.Script, creature: [46_349, 46_361, 46_501, 46_503], name: "HeartAndSoulsGrave"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.HeartAndSouls

  @impl true
  def on_load(_ctx),
    do: [
      {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, :self, false}
    ]

  @impl true
  def on_activate(%{guid: player}, _unit, kind, ctx) when kind in [:activate, :plain] do
    case Context.owner(ctx) do
      %{position: at} ->
        [
          {:signal, {:creature_id, HeartAndSouls.crypt()}, :wake,
           %{player: player, plot: HeartAndSouls.plot(ctx), at: at}}
        ]

      _ ->
        :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.Housing.HeartAndSoulsDirt do
  @moduledoc """
  The Spooky Graveyard's Loosely Packed Dirt (Creature2 46370 to 46373): a dig whose minigame
  passed ("Digging for artifacts", Spell4 45245) tells the crypt
  (`BezgelorWorld.Scripts.Housing.HeartAndSouls`), which says what comes up and takes the patch away.
  """
  use BezgelorWorld.Script, creature: [46_370, 46_371, 46_372, 46_373], name: "HeartAndSoulsDirt"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.HeartAndSouls

  @impl true
  def on_load(_ctx),
    do: [
      {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, :self, false}
    ]

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    case Context.owner(ctx) do
      %{position: at, guid: dirt} ->
        [
          {:signal, {:creature_id, HeartAndSouls.crypt()}, :dug,
           %{player: player, plot: HeartAndSouls.plot(ctx), at: at, dirt: dirt}}
        ]

      _ ->
        :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.Housing.HeartAndSoulsItem do
  @moduledoc """
  A lost item dug up in the Spooky Graveyard (Decrepit Bones 46337, Forgotten Plushie 46338,
  Sorrowful Letter 46339, Aged Dominion Pistols 46340, `BezgelorWorld.Scripts.Housing.HeartAndSouls`):
  it floats over its patch for `float_ms/0` and is gone; no one picks it up (the recordings).
  """
  use BezgelorWorld.Script, creature: [46_337, 46_338, 46_339, 46_340], name: "HeartAndSoulsItem"

  @doc "How long a dug-up item floats (ms; recordings: 9 s and more)."
  def float_ms, do: 10_000

  @impl true
  def on_load(_ctx) do
    [
      {:set_flags, :self,
       %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:auto_attack, :self, false},
      {:timer, :gone, float_ms()}
    ]
  end

  @impl true
  def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.Housing.HeartAndSoulsLostSoul do
  @moduledoc """
  A Lost Soul dug up in the Spooky Graveyard (Lost Draken 46655, Lost Granok 46376,
  `BezgelorWorld.Scripts.Housing.HeartAndSouls`): it attacks, and its death, by whoever, lays the
  spirit of the player who dug it up to rest.
  """
  use BezgelorWorld.Script, creature: [46_655, 46_376], name: "HeartAndSoulsLostSoul"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.HeartAndSouls

  @impl true
  def on_death(_killer, ctx) do
    case Context.spawn_data(ctx) do
      %{player: player, plot: plot} ->
        [
          {:signal, {:creature_id, HeartAndSouls.crypt()}, :laid_to_rest,
           %{player: player, plot: plot}}
        ]

      _ ->
        :ok
    end
  end
end
