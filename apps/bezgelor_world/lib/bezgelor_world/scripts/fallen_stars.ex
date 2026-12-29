defmodule BezgelorWorld.Scripts.FallenStars do
  @moduledoc """
  "Fallen Stars" (Quest2 9621 for the Exiles, 9618 for the Dominion, The Defile; GitHub #3061): the band the player
  gathers for its show in the camp. Modelled on a recording of the Exiles' retail quest ([Sajjuuk, 2015](https://www.youtube.com/watch?v=mY0718xJaSU&t=4126)); what is read
  off it, what is derived and what is a guess is in docs/design/designed-values.md, Quests. In this script:

    * a freed singer appears where they were caught (the Devoured one 6 m from there), for that player alone, says their
      line, and runs off 5 s later;
    * the Desynced Singer stops to answer the player who synced her and then goes on round (once for each player's quest:
      a use that counts for nothing does not stop her); she stays, as the dead lead does;
    * the new lead answers the player who chose them. Who it was is read from the quest's own record of the unit spoken
      with (`used_units`), which is saved with the quest, so it holds over a relog;
    * the hand-in plays the closing scene with that lead (`BezgelorWorld.Cinematic.FallenStars`). Who gave the quest and
      the band of an earlier show are out of the player's view meanwhile: the scene has a band of its own, and no
      quest giver;
    * the lead's music plays from the scene's start on, and to everybody within 25 m of the stage while the band is on;
    * then the band gives its concert on the camp's stage, for everybody there. The lead of the last scene to end
      sings.
  """
  use BezgelorWorld.Script, map: [1061]

  alias BezgelorWorld.Cinematic.FallenStars, as: Scene
  alias BezgelorWorld.Script.Context

  # QuestState
  @accepted 1
  @achieved 2
  @completed 3

  @desynced_step 3
  @choice_step 5

  @thanks_ms 5_000
  # The Desynced Singer stops on her round to answer: 3.5 s and more in the recording, which then looks away.
  @answer_ms 5_000
  @run_speed 6.0

  # The giver goes once the screen is black, and is back when the scene is over, or if the client never says so.
  @black_ms 800
  @curtain_ms Scene.duration_ms() + 15_000

  # A recording of a concert ends after 5 minutes, with the band still on.
  @concert_ms 600_000

  # The unit that sets off the fireworks: its action set, which the client repeats, is their rhythm in a recording.
  @fireworks 65_307

  # No spell damages them and they start no fight.
  @inert %{untargetable: true, passive: true}

  # The way of who is freed at each step: from the caught singer's place (the Devoured Singer's from the other place where
  # Jabbithole's users saw a singer of that name, 6 m from it), then clear in the client's collision geometry for a body of
  # 0.5 m (tools/traversal/world_trace.py). The two quests' singers are caught at the same places.
  @ways %{
    0 => [
      {4331.522, -930.287, -4267.64},
      {4326.6, -930.29, -4272.5},
      {4321.7, -931.7, -4277.4},
      {4316.8, -934.9, -4282.3},
      {4311.9, -936.54, -4287.2},
      {4307.0, -937.59, -4292.1},
      {4302.1, -938.94, -4297.0}
    ],
    1 => [
      {4357.0, -948.38, -4488.0},
      {4354.6, -949.16, -4481.4},
      {4352.2, -950.07, -4474.8},
      {4349.8, -951.0, -4468.2},
      {4347.4, -951.44, -4461.6},
      {4345.0, -951.42, -4455.0}
    ],
    2 => [
      {4615.161, -944.02, -4430.596},
      {4605.0, -945.94, -4434.0},
      {4596.0, -946.75, -4437.0},
      {4586.0, -949.5, -4440.0},
      {4576.0, -951.0, -4443.0},
      {4566.0, -951.38, -4446.0}
    ]
  }

  # The quest's three pieces of music, by the lead who sings: the proxies of its music auras (Spell4 77334, 77576 and 77577,
  # "Q9618/Q9621 - Aura for Music", circles of 25 m), each an endless effect that puts its piece in the place of the
  # zone's music. Heard in recordings: Morgano's and Ravar's repeats every 24.15 s, Nicette's every 26.9 s; the client's Funky
  # Buff and Dance Evolution loop every 24.0 and 26.75 s. Guyen has the piece that is left; his, Berkof's and Ambar's are a
  # guess.
  @dance_evolution 77_337
  @funky_buff 77_578
  @space_club 77_579
  @music %{
    65_070 => @funky_buff,
    65_072 => @dance_evolution,
    65_074 => @space_club,
    63_620 => @funky_buff,
    64_909 => @dance_evolution,
    64_914 => @space_club
  }
  @music_range 25.0
  @music_check_ms 1_000

  # `freed`: by step, who appears and their line.
  # `desynced`: who goes round, and what she answers. `stays`: the units that stay in view once used.
  # `leads`: whom the player can choose, and their answer.
  @shows %{
    9621 => %{
      giver: 65_121,
      freed: %{0 => {65_052, 612_677}, 1 => {65_053, 612_678}, 2 => {65_055, 612_680}},
      desynced: {65_056, 612_679},
      stays: [65_056, 65_057],
      leads: %{65_070 => 613_008, 65_072 => 613_007, 65_074 => 613_011},
      chorus: 65_063,
      chorus_at: [
        {{3990.532, -935.977, -4408.093}, 2.82},
        {{3999.942, -935.974, -4411.854}, -2.249},
        {{3991.215, -935.974, -4413.074}, -2.237},
        {{3995.961, -935.978, -4415.004}, 3.128}
      ],
      lead_at: {{3995.212, -935.974, -4409.966}, -2.761},
      fireworks_at: [
        {3988.5, -936.0, -4412.0},
        {3993.5, -936.0, -4414.1},
        {3998.6, -936.0, -4415.9}
      ]
    },
    9618 => %{
      giver: 63_494,
      freed: %{0 => {63_566, 609_767}, 1 => {63_577, 609_904}, 2 => {64_871, 609_909}},
      desynced: {64_887, 611_257},
      stays: [64_887, 63_616],
      leads: %{63_620 => 595_836, 64_909 => 611_461, 64_914 => 611_462},
      chorus: 63_629,
      chorus_at: [
        {{4145.366, -928.912, -4449.283}, 2.213},
        {{4150.77, -928.912, -4450.535}, 2.326},
        {{4154.594, -928.912, -4439.955}, 2.485},
        {{4156.11, -928.912, -4444.914}, 2.367}
      ],
      lead_at: {{4150.624, -928.945, -4444.79}, 2.347},
      fireworks_at: [
        {4148.012, -928.912, -4452.946},
        {4153.474, -928.933, -4447.484},
        {4159.028, -928.912, -4442.026}
      ]
    }
  }

  @quests Map.keys(@shows)
  @stays for {quest, show} <- @shows, unit <- show.stays, into: %{}, do: {unit, quest}

  # `leads`: the lead each player chose, until their hand-in. `watching`: who sits in the closing scene of which quest.
  # `concerts`: the lead on each stage. `hearing`: the music each player has;
  # `spent`: the pieces taken off since the last look by the timer.
  @impl true
  def on_load(_ctx),
    do: {[], %{leads: %{}, watching: %{}, concerts: %{}, hearing: %{}, spent: []}}

  @impl true
  def on_objective_update(%{guid: player}, quest, step, progress, ctx)
      when is_map_key(@shows, quest) and progress > 0 do
    show = @shows[quest]

    case show.freed do
      %{^step => {creature, line}} ->
        [at | way] = @ways[step]
        free({player, quest, step}, creature, line, at, way)

      _ when step == @desynced_step ->
        thank(ctx, show.desynced)

      _ when step == @choice_step ->
        answer(ctx, player, quest)

      _ ->
        :ok
    end
  end

  def on_objective_update(_player, _quest, _step, _progress, _ctx), do: :ok

  @impl true
  def on_activate(%{guid: player}, %{creature_id: creature, guid: unit}, kind, ctx)
      when is_map_key(@stays, creature) and kind in [:activate, :plain] do
    if Context.quest_state(ctx, player, @stays[creature]) == @accepted,
      do: [{:keep_used, player, unit}],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: player}, quest, new, old, ctx) when quest in @quests do
    s = state(ctx)

    cond do
      new == @achieved ->
        {[], remember(s, ctx, player, quest)}

      new == @completed and old == @achieved ->
        s |> premiere(player, quest) |> music(ctx)

      true ->
        {[], forget(s, player, quest)}
    end
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # Back in the world with the quest to hand in: the choice is in the quest's record.
  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    s =
      for quest <- @quests,
          Context.quest_state(ctx, player, quest) == @achieved,
          reduce: state(ctx),
          do: (s -> remember(s, ctx, player, quest))

    {[], s}
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    s = state(ctx)

    actions =
      [{:cancel_timer, {:black, player}}, {:cancel_timer, {:curtain, player}}] ++
        for quest <- @quests,
            step <- Map.keys(@shows[quest].freed),
            action <- gone({player, quest, step}),
            do: action

    s = Enum.reduce(@quests, s, &forget(&2, player, &1))

    {actions,
     %{s | watching: Map.delete(s.watching, player), hearing: Map.delete(s.hearing, player)}}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_cinematic_end(player, module, ctx),
    do: if(module in Scene.modules(), do: curtain(state(ctx), player), else: :ok)

  @impl true
  def on_timer({:black, player}, _data, ctx) do
    case state(ctx).watching do
      %{^player => {quest, _lead}} ->
        for who <- [{:creature_id, @shows[quest].giver}, {:spawned, {:concert, quest}}],
            do: {:hide_from, player, who}

      _ ->
        []
    end
  end

  def on_timer({:curtain, player}, _data, ctx), do: curtain(state(ctx), player)

  # One leg of a freed singer's way after another; they are gone at its end.
  def on_timer({:run, who}, {_from, []}, _ctx), do: gone(who)

  def on_timer({:run, who} = timer, {from, [to | way]}, _ctx) do
    ms = round(1000 * Context.distance(from, to) / @run_speed)
    [{:move_to, {:spawned, {:freed, who}}, to, @run_speed}, {:timer, timer, ms, {to, way}}]
  end

  def on_timer({:concert_over, quest}, _data, ctx) do
    s = state(ctx)
    {[{:despawn, {:spawned, {:concert, quest}}}], %{s | concerts: Map.delete(s.concerts, quest)}}
  end

  # (A piece put on lands a moment later, and taken off before that it would land all the same and stay: what was taken
  # off is taken off once more here, a second after the last look.)
  def on_timer(:music, _data, ctx) do
    s = state(ctx)
    {actions, new} = music({[], %{s | spent: []}}, ctx)

    late =
      for {player, old} <- Enum.uniq(s.spent),
          new.hearing[player] != old,
          do: {:remove_aura, player, old}

    {late ++ actions, new}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- the freed singers -------------------------------------------------------------------------------

  defp free({player, _quest, _step} = who, creature, line, at, way) do
    tag = {:freed, who}

    gone(who) ++
      [
        {:spawn, creature, at, only_for: player, tag: tag},
        {:set_flags, {:spawned, tag}, @inert},
        {:say, {:spawned, tag}, {:line, line}},
        {:timer, {:run, who}, @thanks_ms, {at, way}}
      ]
  end

  defp gone(who), do: [{:cancel_timer, {:run, who}}, {:despawn, {:spawned, {:freed, who}}}]

  # -- the Desynced Singer -----------------------------------------------------------------------------

  # Asked by the step that is done, not by the use of her, so no use stops her a second time or before her step.
  defp thank(ctx, {singer, line}) do
    for %{guid: unit} <- Context.creatures(ctx, singer),
        action <- [{:pause_patrol, unit, @answer_ms}, {:say, unit, {:line, line}}],
        do: action
  end

  # -- the lead ----------------------------------------------------------------------------------------

  defp answer(ctx, player, quest) do
    lead = chosen(ctx, player, quest)

    case lead && Context.creatures(ctx, lead) do
      [%{guid: unit} | _] -> [{:say, unit, {:line, @shows[quest].leads[lead]}}]
      _ -> :ok
    end
  end

  # The unit the last step counted, from the quest's record.
  defp chosen(ctx, player, quest) do
    leads = @shows[quest].leads

    with %{quests: %{^quest => %{used_units: used}}} <- Context.quest_log(ctx, player) do
      Enum.find_value(used, fn
        {_objective, {creature, _spot}, _at} when is_map_key(leads, creature) -> creature
        _ -> nil
      end)
    else
      _ -> nil
    end
  end

  defp remember(s, ctx, player, quest) do
    case chosen(ctx, player, quest) do
      nil -> s
      lead -> put_in(s.leads[{player, quest}], lead)
    end
  end

  defp forget(s, player, quest), do: %{s | leads: Map.delete(s.leads, {player, quest})}

  # -- the show ----------------------------------------------------------------------------------------

  # (A quest set to achieved without the talk has no choice on record: the first lead sings.)
  defp premiere(s, player, quest) do
    lead = s.leads[{player, quest}] || @shows[quest].leads |> Map.keys() |> Enum.min()

    {[
       {:cinematic, player, Scene.module(lead)},
       {:timer, {:black, player}, @black_ms},
       {:timer, {:curtain, player}, @curtain_ms}
     ], s |> forget(player, quest) |> put_in([:watching, player], {quest, lead})}
  end

  # The player's scene is over: their view is as it was, and the band is on the stage.
  defp curtain(s, player) do
    case Map.pop(s.watching, player) do
      {nil, _watching} ->
        :ok

      {{quest, lead}, watching} ->
        show =
          for who <- [{:creature_id, @shows[quest].giver}, {:spawned, {:concert, quest}}],
              do: {:show_to, player, who}

        timers = [{:cancel_timer, {:black, player}}, {:cancel_timer, {:curtain, player}}]
        {concert, s} = concert(%{s | watching: watching}, quest, lead)
        {timers ++ show ++ concert, s}
    end
  end

  defp concert(s, quest, lead) do
    over = {:timer, {:concert_over, quest}, @concert_ms}

    if s.concerts[quest] == lead,
      do: {[over], s},
      else:
        {[{:despawn, {:spawned, {:concert, quest}}} | band(quest, lead)] ++
           [over | unseen(s, quest)], put_in(s.concerts[quest], lead)}
  end

  defp band(quest, lead) do
    show = @shows[quest]
    tag = {:concert, quest}
    {lead_at, lead_yaw} = show.lead_at

    [{:spawn, Scene.lead(lead), lead_at, tag: tag, yaw: lead_yaw}] ++
      for({at, yaw} <- show.chorus_at, do: {:spawn, show.chorus, at, tag: tag, yaw: yaw}) ++
      for(at <- show.fireworks_at, do: {:spawn, @fireworks, at, tag: tag}) ++
      [{:set_flags, {:spawned, tag}, @inert}]
  end

  # Whoever sits in their own scene does not see a band come on.
  defp unseen(s, quest),
    do:
      for(
        {player, {^quest, _lead}} <- s.watching,
        do: {:hide_from, player, {:spawned, {:concert, quest}}}
      )

  # -- the music ---------------------------------------------------------------------------------------

  # Who sits in the closing scene has its lead's music, and who stands within 25 m of a stage its band's: looked at every
  # second while there is any. The end of a scene puts its lead on the stage in the same step (`curtain/2`), so no look falls
  # between the two.
  defp music({actions, s}, ctx) do
    heard = for p <- Context.players(ctx), piece = piece(s, p), into: %{}, do: {p.guid, piece}

    off = for {player, old} <- s.hearing, heard[player] != old, do: {player, old}
    on = for {player, new} <- heard, s.hearing[player] != new, do: {:apply_aura, player, new}
    changes = for({player, old} <- off, do: {:remove_aura, player, old}) ++ on
    spent = off ++ s.spent

    again =
      if heard == %{} and s.concerts == %{} and spent == [],
        do: [],
        else: [{:timer, :music, @music_check_ms}]

    {actions ++ changes ++ again, %{s | hearing: heard, spent: spent}}
  end

  defp piece(%{watching: watching}, %{guid: guid}) when is_map_key(watching, guid) do
    {_quest, lead} = watching[guid]
    @music[lead]
  end

  defp piece(s, %{position: position}) do
    Enum.find_value(s.concerts, fn {quest, lead} ->
      {stage, _yaw} = @shows[quest].lead_at
      if Context.distance(position, stage) <= @music_range, do: @music[lead]
    end)
  end
end
