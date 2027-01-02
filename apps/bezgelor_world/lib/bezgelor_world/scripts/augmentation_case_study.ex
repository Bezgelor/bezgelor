defmodule BezgelorWorld.Scripts.AugmentationCaseStudy do
  @moduledoc """
  Augmentation Case Study (Quest2 7635, Exiles, Algoroc, Exo-Site 14; GitHub #4361, report 4806): Belle's scanbot Bolt, whom
  each of Belle's Recording Consoles brings to its cage ("Summon Bolt to study the Beta Cage", and Gamma, and Delta).

  The console's own spell (Spell4 40566, a bar of 2 s) does the step, 1.5 s after the bar (its QuestAdvanceObjective rows), and
  the client's tables have the three Bolts (37542 to 37544) and their lines. Nothing but retail's script brought him.

  From recordings of the retail quest (docs/design/designed-values.md, "Augmentation Case Study"): Bolt comes in beside the
  console as the bar ends, flies to the rim of the cage and shines his light on the floor before him, with a line. At Beta
  and Delta he then flies on to a second spot and scans again. Then he is gone.

  He is the player's own, as each player summons him for themselves (designed).
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Script.Context

  # StandStates: his model's State1 is taken to be the light (AP_State0_State1 takes 1 s, AP_State1_Idle holds it).
  @dark 3
  @light 4

  # A scene's steps are `{ms after the bar's end, what}`, each about 0.4 s before the recordings show it, which is how long
  # the client takes to show it: `{:fly, points, metres per second}`, `:scan` (he turns to the cage
  # and shines his light), `:dark`, `{:line, LocalizedText}` and `:leave`. The heights are the floor's: his model hovers.
  # The floor is a prop of the map, over the terrain: his flights go without the client's ground bit (`:off_ground`).
  @scenes %{
    # Beta: round the cage by the left and back to its far side.
    37_594 => %{
      bolt: 37_542,
      cage: {4534.2, -1099.46, -4136.2},
      at: {4531.5, -1099.46, -4128.9},
      steps: [
        {400, {:fly, [{4528.5, -1099.46, -4127.6}], 4.0}},
        {1_600, :scan},
        {2_600, {:line, 347_220}},
        {9_400, :dark},
        {9_700,
         {:fly,
          [
            {4533.0, -1098.5, -4134.0},
            {4528.0, -1098.7, -4138.0},
            {4522.0, -1099.46, -4132.0},
            {4520.0, -1100.6, -4126.0},
            {4517.0, -1100.6, -4123.0}
          ], 7.5}},
        {14_300, {:fly, [{4518.5, -1100.6, -4134.5}, {4527.5, -1099.46, -4143.5}], 4.8}},
        {20_150, {:line, 347_183}},
        {20_200, :scan},
        {25_800, :dark},
        {28_800, :leave}
      ]
    },
    # Gamma: along the rim and a little back; then over the cage, behind which he is gone.
    37_596 => %{
      bolt: 37_543,
      cage: {4507.0, -1097.41, -4266.8},
      at: {4501.0, -1097.81, -4255.5},
      steps: [
        {400, {:fly, [{4511.0, -1097.41, -4258.0}, {4506.3, -1097.41, -4257.5}], 5.0}},
        {3_700, {:line, 347_242}},
        {4_200, :scan},
        {9_400, {:line, 347_246}},
        {15_200, :dark},
        {15_500, {:fly, [{4509.0, -1096.64, -4265.0}, {4511.0, -1096.9, -4271.0}], 7.5}},
        {17_100, :leave}
      ]
    },
    # Delta: over the cage and round behind it to the other side of the console's.
    37_598 => %{
      bolt: 37_544,
      cage: {4710.2, -1078.32, -4297.2},
      at: {4700.5, -1078.17, -4293.0},
      steps: [
        {300, {:fly, [{4701.5, -1078.32, -4291.7}], 3.0}},
        {700, {:line, 347_273}},
        {1_100, :scan},
        {6_900, {:line, 347_275}},
        {12_000, :dark},
        {12_300,
         {:fly,
          [
            {4710.0, -1077.56, -4297.0},
            {4719.0, -1078.32, -4303.0},
            {4721.0, -1078.32, -4294.0},
            {4713.3, -1078.32, -4289.5}
          ], 7.5}},
        {18_100, {:line, 347_272}},
        {18_400, :scan},
        {23_900, :dark},
        {26_900, :leave}
      ]
    }
  }

  # How long he takes to turn at a corner of his way.
  @corner_ms 150

  @impl true
  def on_activate(%{guid: player}, %{creature_id: console}, :activate, ctx)
      when is_map_key(@scenes, console) do
    scene = @scenes[console]
    bolt = {:spawned, {:bolt, player, console}}

    # (One who takes the quest again at once finds him still at work there.)
    if Context.spawned(ctx, {:bolt, player, console}) == [] do
      [
        {:spawn, scene.bolt, scene.at,
         tag: {:bolt, player, console}, only_for: player, keep_height: true},
        {:set_flags, bolt,
         %{
           passive: true,
           invulnerable: true,
           untargetable: true,
           no_loot: true,
           no_experience: true
         }}
        | for({ms, step} <- legs(scene), do: {:timer, {:bolt, player, console, ms}, ms, step})
      ]
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:bolt, player, console, _ms}, step, _ctx),
    do: step(step, {:spawned, {:bolt, player, console}}, @scenes[console])

  @impl true
  def on_remove_from_map(%{guid: player}, ctx) do
    for {console, scene} <- @scenes,
        Context.spawned(ctx, {:bolt, player, console}) != [],
        action <-
          [{:despawn, {:spawned, {:bolt, player, console}}}] ++
            for({ms, _} <- scene.steps, do: {:cancel_timer, {:bolt, player, console, ms}}),
        do: action
  end

  # The scene's steps, each flight from where the one before it ended.
  defp legs(scene) do
    {steps, _} =
      Enum.map_reduce(scene.steps, scene.at, fn
        {ms, {:fly, points, speed}}, from ->
          {{ms, {:fly, [from | points], speed}}, List.last(points)}

        step, from ->
          {step, from}
      end)

    steps
  end

  defp step({:fly, points, speed}, bolt, _scene),
    do: [{:pose, bolt, flight(points, speed), :off_ground}]

  defp step(:scan, bolt, scene),
    do: [{:face, bolt, scene.cage}, {:keep_stand_state, bolt, @light}]

  defp step(:dark, bolt, _scene), do: [{:keep_stand_state, bolt, @dark}]
  defp step({:line, text}, bolt, _scene), do: [{:say, bolt, {:line, text}}]
  defp step(:leave, bolt, _scene), do: [{:despawn, bolt}]

  # The samples of a flight, `{ms, position, look point}`: he looks along each stretch, level, and turns at its corner.
  defp flight(points, speed) do
    {samples, _} =
      points
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.flat_map_reduce(0, fn [a, b], start ->
        stop = start + round(Context.distance(a, b) / speed * 1_000)
        turned = if start == 0, do: 0, else: start + @corner_ms
        {[{turned, a, ahead(a, a, b)}, {stop, b, ahead(b, a, b)}], stop}
      end)

    samples
  end

  # A point level with `at`, on from it the way from `a` to `b`.
  defp ahead({x, y, z}, {ax, _, az}, {bx, _, bz}), do: {x + bx - ax, y, z + bz - az}
end
