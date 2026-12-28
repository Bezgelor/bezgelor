defmodule Mix.Tasks.Bezgelor.Looks.Count do
  @shortdoc "Counts the stored looks the character list would change, from an export"

  @moduledoc """
  Prints what the character list would change in stored looks
  (`BezgelorProtocol.Customization.repair_all/1`): how many characters, by race, sex and
  faction, by body slot and by value, and every one of them with its old and new values. It
  opens no database and writes nothing; it reads the client tables (`BEZGELOR_DATA_DIR`) and
  a file with one JSON object per character:

      mix bezgelor.looks.count looks.jsonl

  The file comes from a query of the look columns alone, no names and no accounts:

      psql -X -At -c "SELECT json_build_object('character_id', c.id, 'race', c.race,
        'sex', c.sex, 'faction_id', c.faction_id, 'labels', a.labels, 'values', a.values,
        'visuals', a.visuals) FROM characters c
        JOIN character_appearances a ON a.character_id = c.id
        WHERE c.deleted_at IS NULL ORDER BY c.id" > looks.jsonl
  """
  use Mix.Task

  alias BezgelorData.Store
  alias BezgelorProtocol.Customization.Count

  @impl true
  def run([file]) do
    Mix.Task.run("app.config")
    {:ok, _} = Application.ensure_all_started(:bezgelor_data)

    # Without the tables every look would count as left alone: say so instead.
    if Store.list(:character_customizations) == [] or Store.list(:customization_labels) == [] do
      Mix.raise("CharacterCustomization or CharacterCustomizationLabel is not loaded")
    end

    file
    |> File.stream!()
    |> Count.parse()
    |> Count.count()
    |> Count.render()
    |> Mix.shell().info()
  end

  def run(_args), do: Mix.raise("usage: mix bezgelor.looks.count FILE")
end
