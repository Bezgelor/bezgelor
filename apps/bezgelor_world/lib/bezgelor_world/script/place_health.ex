defmodule BezgelorWorld.Script.PlaceHealth do
  @moduledoc """
  One health value for each dungeon, adventure, expedition and raid, on normal and
  on veteran. 1.0 is the original game's health, and every one of them is at 1.0. A lower number lowers that place alone. The
  damage has its own (`BezgelorWorld.Script.HeldHazards`); neither knows of the other.

  The one list is `place_health.json` in `bezgelor_data`'s `priv/data` ("One health value for each place" in
  docs/design/designed-values.md); this module reads it when it is compiled.

  **Where it is done.** The health of an encounter's `tuning` is multiplied as it is read from its document (`put/3`,
  `Script.EncounterSpec`). A script that gives a helper it brings a health asks here for it (`of/2`). What a script works out
  from a creature's present maximum (a hard mode, a stronger rival) goes with it by itself.
  """

  alias BezgelorWorld.Script.{Context, Encounter}

  @path Application.app_dir(:bezgelor_data, "priv/data/place_health.json")
  @external_resource @path
  @places @path |> File.read!() |> Jason.decode!() |> Map.fetch!("places") |> Map.new(&{&1["world_id"], %{"normal" => &1["normal"] / 1, "veteran" => &1["veteran"] / 1}})

  @doc "The values: `%{world id => %{\"normal\" => value, \"veteran\" => value}}`."
  @spec all() :: %{pos_integer() => %{String.t() => float()}}
  def all, do: @places

  @doc "A parsed encounter (`Script.EncounterSpec.parse_encounter/1`) of a world with its health multiplied by the world's value in `places`."
  @spec put(map(), pos_integer() | nil, map()) :: map()
  def put(spec, world_id, places) do
    tuning =
      for {difficulty, tuning} <- spec.tuning, into: %{} do
        case {tuning[:health], get_in(places, [world_id, difficulty]) || 1.0} do
          {health, value} when is_integer(health) and value != 1.0 -> {difficulty, %{tuning | health: scaled(health, value)}}
          _ -> {difficulty, tuning}
        end
      end

    %{spec | tuning: tuning}
  end

  @doc "The maximum health a script gives a helper in the zone of `ctx`: `health` times the value of its world and difficulty."
  @spec of(Context.t(), pos_integer()) :: pos_integer()
  def of(ctx, health) when is_integer(health), do: scaled(health, get_in(@places, [ctx.world_id, Encounter.difficulty(ctx)]) || 1.0)

  @doc "`health` times `value`, never below 1."
  @spec scaled(pos_integer(), float()) :: pos_integer()
  def scaled(health, value) when value == 1.0, do: health
  def scaled(health, value), do: max(round(health * value), 1)
end
