defmodule BezgelorWorld.Scripts.GeneticArchives.MalformedMutant do
  @moduledoc """
  The Hideously Malformed Mutant (Genetic Archives, Act 1, objective 2397; Creature2 56178): the encounter block in
  `genetic-archives.json` plus its growths. Research: `docs/raids/genetic-archives.md` ("Minibosses and event rooms").

    * **Uncontrolled Cellular Growths** (56183) come with Mitosis and run at the players. One that reaches a player is
      gone (69929, a DespawnUnit row) and the player carries the **Cellular Leech** (62936): for 30 s it hurts them and,
      more, whoever stands within 2.5 m of them, and **Cellular Breakdown** (69923) makes them take more damage
      (derived: the rows; reference: "each player touched by a growth takes a stacking damage over time and debuff, and
      an area at their feet", "spread out", olbat/ws-strategies mini_bosses_1).
    * **Genetic Consumption** (62733, 3 s, reference: interrupt it): a completed cast eats every growth that still
      stands. Each heals the boss for one and a half times the growth's health (69926, a Transference row) and gives it
      a stack of **Genetic Augmentation** (70490: a tenth more damage, while it fights). Interrupted, it eats none.

  How near a growth has to come (`reach/0`) is designed.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.Context

  # (the tag of the data's Mitosis)
  @growths "squirgs"
  @leech 62_936
  @consumption 62_733
  @eats 69_926
  @augmentation 70_490
  # 69926: its Transference takes 1.5 times the maximum health of the growth.
  @eaten_heal 1.5
  @reach 3.0

  @doc "How near a growth comes to a player to hold on to them (m, designed)."
  def reach, do: @reach

  # (the spells the script does for the boss's casts: Consumption's rows aim at no unit here, and the stack Mitosis
  # would give as well is left out, as how often it casts Mitosis is a guess)
  @impl true
  def on_load(ctx),
    do:
      Encounter.chain(super(ctx), ctx, fn _ctx ->
        [{:set_flags, :self, %{scripted_proxies: [@eats, @augmentation]}}]
      end)

  @impl true
  def update(_elapsed_ms, ctx) do
    with %{phase: phase} when phase != nil <- state(ctx),
         [_ | _] = growths <- growths(ctx) do
      Enum.flat_map(growths, fn growth ->
        ctx
        |> Context.reached(Context.players_in_range(ctx, growth.position, @reach))
        |> Enum.min_by(&Context.distance(&1.position, growth.position), fn -> nil end)
        |> latch(growth, ctx)
      end)
    else
      _ -> :ok
    end
  end

  defp latch(nil, _growth, _ctx), do: []

  defp latch(player, growth, ctx) do
    Logger.debug("[Script] Malformed Mutant: a growth is on #{player.guid}",
      zone_id: ctx.world_id
    )

    [
      {:despawn, growth.guid},
      {:cast, :self, @leech, player.guid,
       field: true, follow_target: true, keep_rotation: true, keep_cast: true}
    ]
  end

  @impl true
  def on_cast_completed(@consumption, _hit, ctx) do
    case {owner(ctx), growths(ctx)} do
      {%{alive?: true} = boss, [_ | _] = growths} ->
        healed = growths |> Enum.map(&round(&1.max_health * @eaten_heal)) |> Enum.sum()

        Logger.info(
          "[Script] Malformed Mutant: Genetic Consumption eats #{length(growths)} growth(s)",
          zone_id: ctx.world_id
        )

        mechanic(ctx, "genetic_consumption", "#{length(growths)}_eaten")

        Enum.flat_map(growths, &[{:despawn, &1.guid}, {:apply_aura, :self, @augmentation}]) ++
          [{:set_health, :self, min(boss.health + healed, boss.max_health)}]

      _ ->
        :ok
    end
  end

  def on_cast_completed(_spell4_id, _hit, _ctx), do: :ok

  @impl true
  def on_evade(ctx),
    do: Encounter.chain(super(ctx), ctx, fn _ctx -> [{:despawn, {:spawned, @growths}}] end)

  @impl true
  def on_death(killer, ctx),
    do:
      Encounter.chain(super(killer, ctx), ctx, fn _ctx -> [{:despawn, {:spawned, @growths}}] end)

  defp growths(ctx) do
    for guid <- Context.spawned(ctx, @growths),
        %{alive?: true} = growth <- [Context.creature(ctx, guid)],
        do: growth
  end

  defp mechanic(ctx, mechanic, outcome) do
    Bezgelor.Events.emit(:encounter_mechanic, %{
      character_id: nil,
      name: "Hideously Malformed Mutant",
      mechanic: mechanic,
      outcome: outcome,
      world_id: ctx.world_id
    })
  end
end
