defmodule BezgelorWorld.Script.HeldHazards.Index do
  @moduledoc "How the records of `held_attacks.json` become damage scales (`BezgelorWorld.Script.HeldHazards`)."

  @doc "The list's `places`: `%{world id => %{normal: scale, veteran: scale}}`."
  @spec places(map()) :: %{pos_integer() => %{normal: float(), veteran: float()}}
  def places(list), do: Map.new(list["places"], &{&1["world_id"], %{normal: &1["normal"] / 1, veteran: &1["veteran"] / 1}})

  @doc "The list's `bosses`: `%{Creature2 id => scale}`."
  @spec bosses(map()) :: %{pos_integer() => float()}
  def bosses(list), do: Map.new(list["bosses"], &{&1["creature_id"], &1["normal"] / 1})

  @doc "The creatures the world bosses' scripts call (`adds` of the list's `bosses`)."
  @spec helpers(map()) :: MapSet.t(pos_integer())
  def helpers(list), do: for(b <- list["bosses"], id <- b["adds"], into: MapSet.new(), do: id)

  @doc """
  The list's `limits`: `%{Creature2 id => %{Spell4 id with the damage row => scale}}`: the share of the full damage an attack
  keeps on normal, whatever its place's or its boss's value is. One whose place hits no harder than that is not lowered once more.
  """
  @spec attacks(map()) :: %{pos_integer() => %{pos_integer() => float()}}
  def attacks(list) do
    for l <- list["limits"], scale = l["scale"] / whole(list, l), scale < 1.0, spell <- l["spells"], reduce: %{} do
      kept -> Map.update(kept, l["creature_id"], %{spell => scale}, &Map.put(&1, spell, scale))
    end
  end

  # What the place or the boss of a record multiplies all its damage by on normal (`HeldHazards.hold/3`).
  defp whole(list, %{"world_id" => world, "creature_id" => id}) do
    record =
      Enum.find(list["places"], &(&1["world_id"] == world)) ||
        Enum.find(list["bosses"], &(id in [&1["creature_id"] | &1["adds"]]))

    if record, do: record["normal"], else: 1.0
  end
end

defmodule BezgelorWorld.Script.HeldHazards do
  @moduledoc """
  One damage value for each dungeon, adventure, expedition and raid, on normal and on veteran, and one for each world boss.
  1.0 is the damage the client's data gives, and every one of them is at 1.0. A lower number lowers that place alone.

  The one list is `held_attacks.json` in `bezgelor_data`'s `priv/data` ("One damage value for each place" in
  docs/design/designed-values.md); this module reads it when it is compiled. Its records:

    * `places`: all that the encounters of an instance deal is multiplied by the place's `normal` or `veteran`: a creature's own
      damage, what it throws from a unit beside or on a player, an enrage's or a phase's scale. With it goes what a script of
      the place deals without an encounter and asks for here (`place/2`: Rage Logic's vents and puddles, Dark Energy). A
      creature without an encounter of its own is not touched.
    * `bosses`: a world boss in the same way, with what his script gives his adds (`adds/1`).
    * `limits`: a single attack of one creature on normal that keeps a share of the full damage. There is none, and none is
      added: every attack has the damage of the client's data.

  **Where it is done.** A place and a boss are scaled in the encounter itself, as it is read from its document (`hold/3`,
  `Script.EncounterSpec`), so its units, its script's hits and a unit that copies its stats go with it. A single attack is
  scaled where a creature's damage is worked out: for a spell's damage row (`Spell.DamageCalculator`, by `Spell.Unit`'s
  `held_attacks`), and for a hit a script deals (`Scripts.BossKit.raw_damage/3`, whose caller names the spell).
  """

  alias BezgelorWorld.Script.HeldHazards.Index

  @path Application.app_dir(:bezgelor_data, "priv/data/held_attacks.json")
  @external_resource @path
  @list @path |> File.read!() |> Jason.decode!()

  @held %{places: Index.places(@list), bosses: Index.bosses(@list)}
  @attacks Index.attacks(@list)
  @helpers Index.helpers(@list)

  @doc "The values of the places and the world bosses (`Index`)."
  @spec all() :: %{places: map(), bosses: map()}
  def all, do: @held

  @doc """
  A parsed encounter (`Script.EncounterSpec.parse_encounter/1`) with its damage scales multiplied by the value of its world, or
  of the world boss it binds (`creature_ids`). `held`: the server's own list (`all/0`), or another one.
  """
  @spec hold(map(), pos_integer() | nil, map()) :: map()
  def hold(spec, world_id, held) do
    %{normal: normal, veteran: veteran} = value(spec, world_id, held)

    spec
    |> own("normal", normal)
    |> own("veteran", veteran)
    |> shared(if(spec.difficulty == "normal", do: normal, else: veteran))
  end

  defp value(%{creature_ids: ids}, world_id, %{places: places, bosses: bosses}) do
    places[world_id] || %{normal: Enum.find_value(ids, 1.0, &bosses[&1]), veteran: 1.0}
  end

  # The creature's own damage (`tuning`), at a difficulty.
  defp own(spec, _difficulty, scale) when scale == 1.0, do: spec

  defp own(spec, difficulty, scale) do
    tuning = Map.merge(%{health: nil, damage_scale: nil}, spec.tuning[difficulty] || %{})
    put_in(spec.tuning[difficulty], %{tuning | damage_scale: (tuning.damage_scale || 1.0) * scale})
  end

  # What it throws, and the scales its actions set.
  defp shared(spec, scale) when scale == 1.0, do: spec

  defp shared(spec, scale) do
    %{
      spec
      | on_spawn: actions(spec.on_spawn, scale),
        on_aggro: actions(spec.on_aggro, scale),
        on_reset: actions(spec.on_reset, scale),
        on_death: actions(spec.on_death, scale),
        phases: Enum.map(spec.phases, &%{&1 | on_enter: actions(&1.on_enter, scale)}),
        enrage: spec.enrage && %{spec.enrage | actions: actions(spec.enrage.actions, scale)},
        abilities:
          Enum.map(spec.abilities, fn a ->
            %{
              a
              | hazard: hazard(a.hazard, scale),
                actions: actions(a.actions, scale),
                after_cast: a.after_cast && %{a.after_cast | actions: actions(a.after_cast.actions, scale)}
            }
          end)
    }
  end

  defp actions(list, scale) do
    Enum.map(list, fn
      {:set_damage_scale, who, x} -> {:set_damage_scale, who, x * scale}
      action -> action
    end)
  end

  defp hazard(%{} = hazard, scale), do: %{hazard | damage_scale: (hazard.damage_scale || 1.0) * scale}
  defp hazard(nil, _scale), do: nil

  @doc "The damage scale a boss's script gives the adds it calls: the world boss's."
  @spec adds(pos_integer()) :: float()
  def adds(creature_id), do: Map.get(@held.bosses, creature_id, 1.0)

  @doc "Is this Creature2 one that a world boss calls into his fight?"
  @spec helper?(term()) :: boolean()
  def helper?(creature_id), do: MapSet.member?(@helpers, creature_id)

  @doc "The damage scale of what a script of a world deals without an encounter, at a difficulty (`\"normal\"`, `\"veteran\"`)."
  @spec place(pos_integer(), String.t()) :: float()
  def place(world_id, "veteran"), do: get_in(@held.places, [world_id, :veteran]) || 1.0
  def place(world_id, "normal"), do: get_in(@held.places, [world_id, :normal]) || 1.0

  @doc "The single attacks of a creature that keep a share, by the Spell4 id of the damage row, or nil; `difficulty` 1 is veteran."
  @spec attacks(term(), integer() | nil) :: %{pos_integer() => float()} | nil
  def attacks(creature_id, difficulty) when difficulty in [nil, 0], do: Map.get(@attacks, creature_id)
  def attacks(_creature_id, _difficulty), do: nil
end
