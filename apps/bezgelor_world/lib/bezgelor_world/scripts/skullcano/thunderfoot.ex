defmodule BezgelorWorld.Scripts.Skullcano.Thunderfoot do
  @moduledoc """
  Thunderfoot (objective 322; Creature2 24475 / 24893): the encounter block in
  `skullcano.json` plus the mushrooms and the tremors. Research: `docs/dungeons/skullcano.md`,
  `docs/research/2026-10-12-skullcano.md`.

    * **The mushrooms** (Colossal Mushroom, Creature2 33071): a Thunder Pound
      (36341 / 40909) or Pulverize (36283) that lands on one destroys it
      and stuns Thunderfoot into a Moment of Opportunity (Spell4 31147, Vulnerability
      5 s; he also stands still for 5 s: designed, the table has no stun). Thunder Pound's
      two circles are read as 16 m in front of him, Pulverize's as 15 m round the player
      it was aimed at (guess: the telegraph geometry is not read).
    * **Seismic Tremor** (36437, a 100 m circle after both): the guide says to
      jump. Its push and its damage do not land on a player in a jump (the rows'
      own target prerequisites 12848, 26484 and 26485: Prerequisite type 86,
      `Zone.Jump`). By the same rule a player in the circle who was not in a jump
      tells the map script (`tremor_hit`, challenge 942 "Jump... Jump Around").

  Signals: `boss_engaged` / `boss_reset` / `boss_down` (the JSON's), `tremor_hit` to the
  map. Events: `encounter.mechanic`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}

  @mushroom 33_071
  @moo 31_147
  @moo_stand_ms 5_000
  @pounds [36_341, 40_909]
  @pulverize 36_283
  @tremor 36_437
  @pound_reach 16.0
  @pulverize_reach 15.0

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx -> {[], Map.put(state(ctx), :aimed, nil)} end)
  end

  # An attack that is followed by a tremor: remember where it was aimed.
  @impl true
  def on_timer({:ability, index} = name, data, ctx) do
    ability = Enum.at(args(ctx).abilities, index)
    result = super(name, data, ctx)

    if ability && ability.name in ["Thunder Pound", "Pulverize"] do
      Encounter.chain(result, ctx, fn ctx ->
        {[], %{state(ctx) | aimed: aimed_at(ctx, result)}}
      end)
    else
      result
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_spell_hit(spell4_id, hit, ctx) do
    cond do
      spell4_id in @pounds -> smash(ctx, owner_position(ctx), @pound_reach)
      spell4_id == @pulverize -> smash(ctx, state(ctx).aimed || owner_position(ctx), @pulverize_reach)
      spell4_id == @tremor -> tremor(ctx, hit)
      true -> :ok
    end
  end

  # The mushrooms in reach of the attack are destroyed; one Moment of Opportunity however many.
  defp smash(_ctx, nil, _reach), do: :ok

  defp smash(ctx, point, reach) do
    caught = for c <- Context.creatures(ctx, @mushroom), c.alive?, Context.distance(c.position, point) <= reach, do: c

    if caught == [] do
      :ok
    else
      Logger.info("[Script] Thunderfoot destroys #{length(caught)} mushroom(s): Moment of Opportunity", zone_id: ctx.world_id)
      Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Thunderfoot", mechanic: "mushroom", outcome: "destroyed"})

      Enum.map(caught, &{:despawn, &1.guid}) ++
        [{:cast, :self, @moo, :self}, {:hold, :self, @moo_stand_ms}]
    end
  end

  defp tremor(ctx, hit) do
    # `hit` is everyone in the circle, the players its rows passed over too.
    caught = for guid <- hit, %{alive?: true} <- [Context.player(ctx, guid)], do: guid
    hit_standing = Enum.reject(caught, &Context.jumping?(ctx, &1))
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Thunderfoot", mechanic: "seismic_tremor", outcome: "hit_#{length(hit_standing)}_of_#{length(caught)}"})

    if hit_standing == [], do: :ok, else: [{:signal, :map, "tremor_hit", %{"players" => hit_standing}}]
  end

  defp owner_position(ctx) do
    case owner(ctx) do
      %{position: p} -> p
      _ -> nil
    end
  end

  # Where the attack was aimed: the player a Pulverize was cast at (the leap's landing).
  defp aimed_at(ctx, result) do
    actions =
      case result do
        {list, _} when is_list(list) -> list
        list when is_list(list) -> list
        _ -> []
      end

    case Enum.find(actions, &match?({:cast, :self, @pulverize, guid} when is_integer(guid), &1)) do
      {:cast, :self, _, guid} ->
        case Context.player(ctx, guid) do
          %{position: p} -> p
          _ -> nil
        end

      _ ->
        nil
    end
  end

  @impl true
  def on_evade(ctx), do: Encounter.chain(super(ctx), ctx, fn ctx -> {[], %{state(ctx) | aimed: nil}} end)

  @impl true
  def on_death(killer, ctx), do: Encounter.chain(super(killer, ctx), ctx, fn ctx -> {[], %{state(ctx) | aimed: nil}} end)
end
