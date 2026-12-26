defmodule BezgelorWorld.Scripts.Swallowed do
  @moduledoc """
  The quests in which somebody has been eaten: "An Ooze Ate My Brother!" (7964, Dominion, GitHub #3158), its Exile twin
  "An Ooze Ate My Lover!" (8044) and "Eaten!" (3297, Deradune). Each has one step the player sees, "Find <somebody>",
  whose units are the beasts, and a hidden tally of the same beasts: 15 oozes, 4 mammodins.

  **The one eaten is in the beast whose death fills the tally.** A recording of "Eaten!" on the retail servers (youtube
  -DUw6GjDXHQ, 24:55 to 27:52) shows it: the quest is taken, three mammodins die, and out of the fourth comes Scout
  Furlo. The oozes' client data say the same of theirs: Farlo's and Nooks' calls ring while the tally stands at 5 and at
  10 and is not done (CommunicatorMessages 3915, 3917, 4020 and 4021; the client rings them from the tally it is
  sent), and Jabbithole's users saw Farlo at 45 places all over the oozes' ground, Nooks at 76 and Furlo at 80 over the
  mammodins'. No recording of the ooze quests is known: that the brother is in the fifteenth ooze, and that he stands where
  it fell, is inferred from "Eaten!" and these data.

  In the recording of "Eaten!" the mammodin bursts and leaves no body, and Furlo stands in its place. So the beast's body
  leaves the view of the player whose tally it filled.

  The step is this script's (`objectives:`), and a kill does the tally alone. When it is full, the one eaten stands
  a second later where the beast fell, for that player only, and the step is done.

    * **"Eaten!"** has more: the mammodin with Furlo in it speaks with his voice as it is hit and as it dies, a panel tells
      of its bursting, he calls once at half the tally, takes the quest in on the spot, and says a line after.
    * **The camps.** Furlo Gre and Vessa stand in one place until the brother or lover is found and in another, with him
      beside them, from then on: the quest's two alternate receivers are under prerequisites of its own state (16207 to
      16210). Vessa's first place is where she was captured, not her receiver location 32167. A player of the quest's
      faction sees the one that holds.

  A character whose save has the step done and the oozes' tally short has nothing on screen to do: the tally is made up
  when they come into the zone.

  Designed (docs/design/designed-values.md, Quests): how long the one found stays, and when the beast's body
  leaves the view.
  """
  use BezgelorWorld.Script, map: [22, 1061], objectives: [4299, 14_378, 14_544]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Quest.Info
  alias BezgelorWorld.Script.Context

  @accepted 1
  @achieved 2
  @completed 3

  @oozes [38_073, 48_126, 49_493, 62_214]
  @mammodins [15_600, 61_490, 61_492, 61_531]

  # `step` and `tally`: the objectives' ids and indexes. `camps`: {creature, {x, z}} before and after.
  @quests %{
    7964 => %{
      faction: 166,
      step: {14_378, 0},
      tally: {14_379, 1},
      beasts: @oozes,
      eaten: 39_136,
      before: [{39_135, {2276.28, -392.22}}],
      after: [{39_135, {1975.69, -552.67}}, {39_136, {1973.32, -555.25}}]
    },
    8044 => %{
      faction: 167,
      step: {14_544, 0},
      tally: {14_545, 1},
      beasts: @oozes,
      eaten: 40_080,
      before: [{40_081, {1720.86, -649.65}}],
      after: [{40_081, {1959.65, -556.51}}, {40_080, {1961.36, -553.40}}]
    },
    3297 => %{
      faction: 166,
      step: {4299, 1},
      tally: {7943, 0},
      beasts: @mammodins,
      eaten: 10_278,
      before: [],
      after: [],
      call: 191_554,
      hit: 191_572,
      dies: 191_573,
      panel: 193_224,
      thanks: 94_941
    }
  }

  @out_ms 1_000
  # The body fades from the player's view within about a second (seen in the client), and lies in the zone for at most 30 s
  # (`Zone.Creatures`).
  @bursts_ms 400
  @body_ms 31_000
  @panel_ms 5_000
  @stay_ms 60_000
  @leave_ms 10_000
  # A unit of a camp was placed this near its place.
  @at_camp 3.0

  @doc """
  The quests `beast` is a beast of for a player with `log_of` (`fn quest_id -> {state, objectives} end`) whose next kill
  fills the tally: the beast with somebody in it.
  """
  def inside(beast, log_of) do
    for {quest_id, %{beasts: beasts} = q} <- @quests,
        beast in beasts,
        {@accepted, progress} when is_list(progress) <- [log_of.(quest_id)],
        open?(q, progress),
        last_one?(quest_id, q, progress),
        do: {quest_id, q}
  end

  @impl true
  def on_load(_ctx), do: {[], %{due: %{}}}

  # -- the tally ------------------------------------------------------------------------------------

  @impl true
  def on_objective_update(%{guid: guid, position: at}, quest_id, index, progress, ctx)
      when is_map_key(@quests, quest_id) do
    q = @quests[quest_id]
    now = Context.quest_objectives(ctx, guid, quest_id) || []

    cond do
      Context.quest_state(ctx, guid, quest_id) != @accepted ->
        :ok

      index == elem(q.step, 1) ->
        make_up(guid, quest_id, q, now)

      not open?(q, now) ->
        :ok

      progress >= full(quest_id, q) ->
        due(ctx, guid, quest_id, at)

      is_map_key(q, :call) and progress * 2 == full(quest_id, q) ->
        [{:talking_head, guid, {:text, q.call, q.eaten}}]

      true ->
        :ok
    end
  end

  def on_objective_update(_player, _quest_id, _index, _progress, _ctx), do: :ok

  # The quest counts a kill before the scripts hear of the death, so those whose tally it filled are due by now.
  @impl true
  def on_unit_death(%{type: :creature, guid: beast, creature_id: id, position: at}, _killer, ctx) do
    %{due: due} = s = state(ctx)

    filled =
      for {{_guid, quest_id} = key, %{fell: nil}} <- due, id in @quests[quest_id].beasts, do: key

    # The beast speaks once, however many players' tallies it filled; each of them has the panel.
    lines =
      for {_guid, quest_id} <- filled, %{dies: line} <- [@quests[quest_id]], uniq: true, do: line

    panels =
      for {guid, quest_id} <- filled, %{panel: panel} <- [@quests[quest_id]], do: {guid, panel}

    {for(line <- lines, do: {:say, beast, {:text_id, line}}) ++
       for(
         {guid, panel} <- panels,
         do:
           {:packet, guid,
            ServerStoryPanelCustomShow.new(:default, panel, duration_ms: @panel_ms)}
       ) ++
       for({guid, _quest_id} <- filled, do: {:timer, {:bursts, guid, beast}, @bursts_ms}),
     %{s | due: Enum.reduce(filled, due, fn key, acc -> put_in(acc[key].fell, at) end)}}
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def on_timer({:out, guid, quest_id, _ref} = name, _data, ctx) do
    s = state(ctx)
    key = {guid, quest_id}

    case s.due[key] do
      %{timer: ^name, fell: fell, fallback: fallback} ->
        {rescue_actions(ctx, guid, quest_id, fell || fallback),
         %{s | due: Map.delete(s.due, key)}}

      _ ->
        {[], s}
    end
  end

  # Nothing is left of the beast for the player whose tally it filled: its body would hide the one who stands where it lay.
  def on_timer({:bursts, guid, beast}, _data, _ctx),
    do: [{:hide_from, guid, beast}, {:timer, {:body_gone, guid, beast}, @body_ms}]

  def on_timer({:body_gone, guid, beast}, _data, _ctx), do: [{:show_to, guid, beast}]

  def on_timer({:gone, guid, quest_id}, _data, _ctx),
    do: [{:despawn, {:spawned, tag(guid, quest_id)}}]

  def on_timer(_name, _data, _ctx), do: :ok

  defp rescue_actions(ctx, guid, quest_id, {_, height, _} = place) do
    q = @quests[quest_id]

    with %{position: {x, _, z}} <- Context.player(ctx, guid),
         @accepted <- Context.quest_state(ctx, guid, quest_id),
         progress when is_list(progress) <- Context.quest_objectives(ctx, guid, quest_id),
         true <- ready?(quest_id, q, progress) do
      tag = tag(guid, quest_id)

      stays =
        if is_map_key(q, :thanks), do: [], else: [{:timer, {:gone, guid, quest_id}, @stay_ms}]

      [
        {:spawn, q.eaten, place, %{tag: tag, only_for: guid}},
        # (at his own height: `CreatureCombat.script_face/4` tilts a unit to a point higher or lower)
        {:face, {:spawned, tag}, {x, height, z}},
        {:advance_objective, guid, elem(q.step, 0), 1}
      ] ++ stays
    else
      _ -> []
    end
  end

  # The same player can take the quest again at the same place. Only this timer owns the rescue.
  # `fell` is nil until the beast's death is heard of (`on_unit_death/3`).
  defp due(ctx, guid, quest_id, at, fell \\ nil) do
    {cancel, s} = cancel_due(state(ctx), guid, quest_id)
    name = {:out, guid, quest_id, make_ref()}
    pending = %{timer: name, fallback: at, fell: fell}
    {cancel ++ [{:timer, name, @out_ms}], put_in(s.due[{guid, quest_id}], pending)}
  end

  defp cancel_due(s, guid, quest_id) do
    case Map.pop(s.due, {guid, quest_id}) do
      {nil, _} -> {[], s}
      {%{timer: name}, due} -> {[{:cancel_timer, name}], %{s | due: due}}
    end
  end

  # -- players come and go --------------------------------------------------------------------------

  @impl true
  def on_add_to_map(%{type: :player, guid: guid, position: at} = player, ctx) do
    for {quest_id, q} <- @quests, reduce: {[], state(ctx)} do
      {actions, s} ->
        progress = Context.quest_objectives(ctx, guid, quest_id) || []
        more = camps(ctx, player, quest_id, q)

        cond do
          Context.quest_state(ctx, guid, quest_id) != @accepted ->
            {actions ++ more, s}

          ready?(quest_id, q, progress) ->
            {out, s} = due(%{ctx | state: s}, guid, quest_id, at, at)
            {actions ++ more ++ out, s}

          true ->
            {actions ++ more ++ make_up(guid, quest_id, q, progress), s}
        end
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx) do
    for quest_id <- Map.keys(@quests), reduce: {[], state(ctx)} do
      {actions, s} ->
        {cancel, s} = cancel_due(s, guid, quest_id)
        {actions ++ cancel ++ [{:despawn, {:spawned, tag(guid, quest_id)}}], s}
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: guid} = player, quest_id, new, _old, ctx)
      when is_map_key(@quests, quest_id) do
    q = @quests[quest_id]
    tag = tag(guid, quest_id)

    leaves =
      case {new, q} do
        {@accepted, _} ->
          []

        {@achieved, _} ->
          []

        {@completed, %{thanks: line}} ->
          [
            {:say, {:spawned, tag}, {:text_id, line}},
            {:timer, {:gone, guid, quest_id}, @leave_ms}
          ]

        {@completed, _} ->
          []

        _ ->
          [{:despawn, {:spawned, tag}}]
      end

    {cancel, s} = cancel_due(state(ctx), guid, quest_id)
    {cancel ++ leaves ++ camps(ctx, player, quest_id, q), s}
  end

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  defp camps(ctx, %{guid: guid, faction: faction}, quest_id, %{faction: faction} = q) do
    found? = Context.quest_state(ctx, guid, quest_id) in [@achieved, @completed]
    {seen, unseen} = if found?, do: {q.after, q.before}, else: {q.before, q.after}

    for(unit <- at_camp(ctx, seen), do: {:show_to, guid, unit}) ++
      for(unit <- at_camp(ctx, unseen), do: {:hide_from, guid, unit})
  end

  defp camps(_ctx, _player, _quest_id, _q), do: []

  defp at_camp(ctx, places) do
    for {creature, place} <- places,
        unit <- Context.placed_at(ctx, creature, place, @at_camp),
        do: unit
  end

  # -- the two objectives ---------------------------------------------------------------------------

  # The step is done and the tally, which the quest needs, is short.
  defp make_up(guid, quest_id, %{tally: {id, index}} = q, progress) do
    missing = full(quest_id, q) - (Enum.at(progress, index) || 0)

    if progress != [] and not open?(q, progress) and missing > 0 and
         not Info.optional?(objective(quest_id, index)),
       do: [{:advance_objective, guid, id, missing}],
       else: []
  end

  defp open?(%{step: {_id, index}}, progress), do: Enum.at(progress, index) == 0

  defp ready?(quest_id, %{tally: {_, index}} = q, progress),
    do: open?(q, progress) and (Enum.at(progress, index) || 0) >= full(quest_id, q)

  defp last_one?(quest_id, %{tally: {_id, index}} = q, progress) do
    tally = objective(quest_id, index)
    left = full(quest_id, q) - (Enum.at(progress, index) || 0)
    left > 0 and left * tally.count <= full(quest_id, q)
  end

  defp full(quest_id, %{tally: {_id, index}}), do: Info.max_progress(objective(quest_id, index))

  defp objective(quest_id, index) do
    {:ok, info} = Info.get(quest_id)
    Enum.at(info.objectives, index)
  end

  defp tag(guid, quest_id), do: {:eaten, guid, quest_id}
end

defmodule BezgelorWorld.Scripts.Swallowed.Beast do
  @moduledoc """
  A Stonetusk mammodin of "Eaten!" with Scout Furlo in it (`BezgelorWorld.Scripts.Swallowed`): the first hit of the player
  whose tally its death would fill makes it speak with his voice, once a fight.
  """
  use BezgelorWorld.Script, creature: [15_600, 61_490, 61_492, 61_531]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Swallowed

  @class_names %{
    1 => "Warrior",
    2 => "Engineer",
    3 => "Esper",
    4 => "Medic",
    5 => "Stalker",
    7 => "Spellslinger"
  }

  @impl true
  def on_add_to_map(_ctx), do: {[], %{spoke?: false}}

  @impl true
  def on_damaged(attacker, _amount, ctx) do
    with false <- spoke?(ctx),
         %{alive?: true, creature_id: beast} <- Context.owner(ctx),
         %{class: class} <- Context.player(ctx, attacker),
         log_of =
           &{Context.quest_state(ctx, attacker, &1), Context.quest_objectives(ctx, attacker, &1)},
         [{_quest, %{hit: text_id}} | _] <- Swallowed.inside(beast, log_of),
         {:ok, line} <- BezgelorData.get_text(text_id) do
      {[{:say, :self, String.replace(line, "$(player.class)", Map.get(@class_names, class, ""))}],
       %{spoke?: true}}
    else
      _ -> :ok
    end
  end

  @impl true
  def on_reset(_ctx), do: {[], %{spoke?: false}}

  @impl true
  def on_death(_killer, _ctx), do: {[], %{spoke?: false}}

  defp spoke?(ctx), do: match?(%{spoke?: true}, state(ctx))
end
