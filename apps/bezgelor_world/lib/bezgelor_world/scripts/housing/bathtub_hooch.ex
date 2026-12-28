defmodule BezgelorWorld.Scripts.Housing.BathtubHooch do
  @moduledoc """
  This Ain't No Bathtub Hooch! (challenge 649), the challenge of the Moonshiner Cabin (plug 261):
  "Stomp grapes, collect the juice, and brew it at the still", 27 steps in 1:00. Its units stand on
  the plot by `BezgelorWorld.Housing.PlugChallenges` and `Zone.HousingPlugs`. This script is the
  grape vat's (the Purple Effect, Creature2 49012, an invisible unit on the grapes) and keeps each
  player's place in the brew; the stations tell it when they are used
  (`BezgelorWorld.Scripts.Housing.HoochStation`).

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md; a recording, and the wiki
  page: "jump on the grapes 20 times, use the spout on the vat, and then use the bucket beneath it",
  then at the still "hold use, tap use rapidly, and hit use when cursor over highlighted segment of
  a bar", "always starts with the tap rapidly type and then switches randomly between the 3 types"):

    1. the first jump into the vat starts it; each jump counts, to 20, and the Datachron says "Drain the
       juice by using the spigot outside the tub!" (text 626205);
    2. the **Spigot** (39144, "Collect Juice"): 21, and the Datachron says "Collect the juice in a
       bucket!" (text 360816);
    3. the **Collection Bucket** (48559, "Collecting Juice"): 22, "Bring the Juice to the still!"
       (441820);
    4. the **Still** (39158, "Filling the Still", a tap-rapidly interaction): 23, then four prompts,
       each one of the three at random: the Still again ("Add more juice to the still!", 441850),
       the **Oven** (48562, "Stoking the Fire", a timing bar: "Stoke the fire to keep it hot!",
       441821) or the **Pressure Gauge** (48563, "Releasing Pressure", press and hold: "Release some
       pressure to prevent explosions!", 441846); the prompted unit counts, to 27.

  The client has three more texts of each prompt (441855, 441968 and 441977 for the Oven, 441848,
  441969 and 441972 for the Gauge, 441856, 441974 and 441975 for the Still), worded the same; the
  first of each is sent. No table names the lines of the first two steps (626205, and 626208 "Stomp grapes
  into juice."), and our notes of the recording have no line there; when they are said is ours.

  Designed (docs/design/designed-values.md, "Housing plug challenges"): a jump is the player rising
  `take_off_rise/0` m or more between two looks (`watch_ms/0` apart: a jump's speed, which walking
  over the grapes does not reach) and coming down `landing_drop/0` m from the top of the jump within
  `max_air_ms/0`, wherever it lands (the grapes lie from 0.7 to 3.5 m above the ground, in clumps),
  within `vat_radius/0` m of the vat's centre; a unit used out of turn, or a jump after the 20th before the
  Spigot is used, counts nothing, and the Datachron says again the step the brew waits for
  (`waiting_text/2`): without a word at 20, the count looks stuck. Logs `[Hooch]`.
  """
  use BezgelorWorld.Script, creature: [49_012], name: "HoochVat"

  require Logger

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Script.Context

  @challenge 649
  # Its goal is 27 (ChallengeTier 1655): 20 jumps and seven uses.
  @stomps 20
  @goal 27

  @vat 49_012
  @spigot 39_144
  @bucket 48_559
  @still 39_158
  @oven 48_562
  @gauge 48_563

  @datachron 23
  @prompts %{@still => 441_850, @oven => 441_821, @gauge => 441_846}
  @step_texts %{@vat => 626_205, @spigot => 360_816, @bucket => 441_820}
  @stomp_text 626_208

  @watch_ms 200
  # The grape clumps lie up to 5.6 m from the vat's centre (their props in the plug's cell), the
  # vat's wall a little further.
  @vat_radius 6.5
  # Measured in the client (2026-12-19): a jump's first look rises 0.70 to 1.74 m, walking over the
  # clumps at most 0.60 m; a jump comes down within 0.6 to 1.0 s.
  @take_off_rise 0.6
  @landing_drop 0.4
  @max_air_looks 6

  @doc "Challenge 649."
  def challenge, do: @challenge

  @doc "The stations: Spigot, Collection Bucket, Still, Oven, Pressure Gauge."
  def stations, do: [@spigot, @bucket, @still, @oven, @gauge]

  @doc "The units the brew prompts at random after the first fill of the still."
  def prompted, do: Map.keys(@prompts)

  @doc "The Datachron text of a prompt or of the step after a station or the vat (text ids)."
  def prompt_text(station), do: Map.get(@prompts, station)
  def after_text(station), do: Map.get(@step_texts, station)

  @doc "How often the vat looks at the players in it (ms)."
  def watch_ms, do: @watch_ms

  @doc "The vat's radius (m, on the ground)."
  def vat_radius, do: @vat_radius

  @doc "How far a player in the vat rises between two looks for a jump (m)."
  def take_off_rise, do: @take_off_rise

  @doc "How far a jumping player comes down from the top of its jump for the jump to count (m)."
  def landing_drop, do: @landing_drop

  @doc "How long a jump may last before it is taken for no jump (ms)."
  def max_air_ms, do: @max_air_looks * @watch_ms

  @doc "The plot a challenge unit stands on (its `script_data`), or nil."
  def plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self,
        %{passive: true, stationary: true, untargetable: true, invulnerable: true}},
       {:timer, :watch, @watch_ms}
     ], %{feet: %{}, prompt: %{}}}
  end

  @impl true
  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)

    case Context.owner(ctx) do
      %{position: {_, _, _} = vat} ->
        in_vat =
          for p <- Context.players(ctx),
              p.alive?,
              in_vat?(p.position, vat),
              into: %{},
              do: {p.guid, p.position}

        {feet, stomped} =
          Enum.reduce(in_vat, {%{}, []}, fn {guid, {_, y, _}}, {feet, stomped} ->
            {foot, stomp?} = step(Map.get(s.feet, guid), y)
            {Map.put(feet, guid, foot), if(stomp?, do: [guid | stomped], else: stomped)}
          end)

        actions = Enum.flat_map(Enum.reverse(stomped), &stomp(&1, ctx))
        {actions ++ [{:timer, :watch, @watch_ms}], %{s | feet: feet}}

      _ ->
        [{:timer, :watch, @watch_ms}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @doc """
  One look at a player in the vat: `{foot, stomped?}` from the last foot and its height now. On the
  grapes the foot keeps the height of the last look (`last`); a rise of `take_off_rise/0` since then
  is a jump (`air`, its top in `peak`, its looks in `looks`), and coming down `landing_drop/0` from
  the top ends it and counts it, at any height: the grapes are not flat. A jump that has not come
  down within `max_air_ms/0` was no jump (a climb onto the clumps), and counts nothing.
  """
  def step(nil, y), do: {%{last: y, air: false, peak: y, looks: 0}, false}

  def step(%{air: false, last: last} = foot, y) do
    if y - last >= @take_off_rise,
      do: {%{foot | air: true, peak: y, looks: 0}, false},
      else: {%{foot | last: y}, false}
  end

  def step(%{air: true, peak: peak, looks: looks} = foot, y) do
    cond do
      y <= peak - @landing_drop -> {grounded(foot, y), true}
      looks + 1 >= @max_air_looks -> {grounded(foot, y), false}
      true -> {%{foot | peak: max(peak, y), looks: looks + 1}, false}
    end
  end

  defp grounded(foot, y), do: %{foot | air: false, last: y, peak: y, looks: 0}

  # On the grapes: within the vat's radius, from the ground (the vat's marker stands 2.4 m above
  # it, the lowest grapes 0.7 m) to well over the highest grapes.
  defp in_vat?({x, y, z}, {vx, vy, vz}),
    do: (x - vx) ** 2 + (z - vz) ** 2 <= @vat_radius ** 2 and y >= vy - 2.9 and y <= vy + 6.0

  defp in_vat?(_, _), do: false

  # A jump in the vat: the first starts the challenge and counts, the others count to 20, where the
  # Datachron sends the player to the Spigot, and again at each further jump until it is used.
  defp stomp(player, ctx) do
    case Context.challenge(ctx, player, @challenge) do
      nil ->
        [
          {:challenge, player, :start, @challenge},
          {:challenge, player, {:advance, 1}, @challenge}
        ]

      %{count: n} when n < @stomps ->
        advance = {:challenge, player, {:advance, 1}, @challenge}

        if n + 1 == @stomps,
          do: [advance | hint(player, waiting(@stomps, nil), ctx)],
          else: [advance]

      %{count: n} when n == @stomps ->
        hint(player, waiting(n, nil), ctx)

      _ ->
        []
    end
  end

  @impl true
  def on_signal(:hooch_used, %{player: player, station: station, plot: plot}, ctx) do
    s = Context.state(ctx)

    with true <- plot == plot(ctx),
         %{count: n} <- Context.challenge(ctx, player, @challenge),
         {:ok, next} <- turn(n, station, Map.get(s.prompt, player)) do
      Logger.debug("[Hooch] #{player} used #{station} at #{n}/#{@goal}")
      advance = {:challenge, player, {:advance, 1}, @challenge}
      prompt = if next, do: Map.put(s.prompt, player, next), else: Map.delete(s.prompt, player)
      {[advance | hint(player, waiting(n + 1, next), ctx)], %{s | prompt: prompt}}
    else
      # Out of turn: the step it waits for, again (the use key stays on the unit last used while it
      # is in reach, so the player may not have meant this one).
      :no ->
        %{count: n} = Context.challenge(ctx, player, @challenge)
        hint(player, waiting(n, Map.get(s.prompt, player)), ctx)

      _ ->
        :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @doc """
  Whether using `station` at count `n` (with `prompt` the unit last prompted) is the brew's next
  step: `{:ok, next}` with the unit to prompt next (nil: none, the step's own text if it has one), or
  `:no`.
  """
  def turn(@stomps, @spigot, _prompt), do: {:ok, nil}
  def turn(n, @bucket, _prompt) when n == @stomps + 1, do: {:ok, nil}
  def turn(n, @still, _prompt) when n == @stomps + 2, do: {:ok, random_prompt()}
  def turn(n, station, station) when n > @stomps + 2 and n < @goal - 1, do: {:ok, random_prompt()}
  def turn(n, station, station) when n == @goal - 1, do: {:ok, nil}
  def turn(_n, _station, _prompt), do: :no

  @doc """
  The Datachron text of the step the brew waits for at count `n` (with `prompt` the unit last
  prompted), said again when a unit is used out of turn; nil after the last.
  """
  def waiting_text(n, prompt) do
    case waiting(n, prompt) do
      {text_id, _station} -> text_id
      nil -> nil
    end
  end

  @doc """
  The step the brew waits for at count `n` (with `prompt` the unit last prompted): `{text_id,
  station}`, the Datachron's line and the unit to use (the vat for the jumps), or nil (after the last).
  """
  def waiting(n, _prompt) when n < @stomps, do: {@stomp_text, @vat}
  def waiting(n, _prompt) when n == @stomps, do: {after_text(@vat), @spigot}
  def waiting(n, _prompt) when n == @stomps + 1, do: {after_text(@spigot), @bucket}
  def waiting(n, _prompt) when n == @stomps + 2, do: {after_text(@bucket), @still}

  def waiting(n, prompt) when n > @stomps + 2 and n < @goal and is_integer(prompt),
    do: {prompt_text(prompt), prompt}

  def waiting(_n, _prompt), do: nil

  defp random_prompt, do: Enum.random(prompted())

  # The Datachron's line, said by the unit to use next (the chat line's unit): the client draws a
  # line with a unit as a text bubble over it, so the line points at the unit.
  defp hint(_player, nil, _ctx), do: []

  defp hint(player, {text_id, station}, ctx) when is_integer(text_id) do
    case BezgelorData.get_text(text_id) do
      {:ok, text} ->
        [
          {:packet, player,
           %ServerChat{channel_type: @datachron, text: text, unit_id: station_unit(ctx, station)}}
        ]

      :error ->
        []
    end
  end

  defp hint(_player, _, _ctx), do: []

  # The plot's unit of a station: the one nearest the vat (each Moonshiner Cabin has its own).
  defp station_unit(ctx, station) do
    with %{position: vat} <- Context.owner(ctx),
         [_ | _] = units <- Context.creatures(ctx, station) do
      Enum.min_by(units, &Context.distance(&1.position, vat)).guid
    else
      _ -> 0
    end
  end
end

defmodule BezgelorWorld.Scripts.Housing.HoochStation do
  @moduledoc """
  The Moonshiner Cabin's stations (Spigot 39144, Collection Bucket 48559, Still 39158, Oven 48562,
  Pressure Gauge 48563): a use tells the plot's vat, which keeps the brew's order
  (`BezgelorWorld.Scripts.Housing.BathtubHooch`). The Still, Oven and Gauge are used through their
  client-side interactions (Spell4 41309, 46906, 46905); a use counts once the interaction succeeds.
  """
  use BezgelorWorld.Script,
    creature: [39_144, 48_559, 39_158, 48_562, 48_563],
    name: "HoochStation"

  alias BezgelorWorld.Scripts.Housing.BathtubHooch

  @vat 49_012

  @impl true
  def on_load(_ctx),
    do: [{:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}}]

  @impl true
  def on_activate(%{guid: player}, %{creature_id: station}, :activate, ctx) do
    [
      {:signal, {:creature_id, @vat}, :hooch_used,
       %{player: player, station: station, plot: BathtubHooch.plot(ctx)}}
    ]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
