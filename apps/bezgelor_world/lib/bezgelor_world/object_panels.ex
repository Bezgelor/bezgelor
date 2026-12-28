defmodule BezgelorWorld.ObjectPanels do
  @moduledoc """
  What an object of the world tells the player who uses it, in a story panel: the signs of the Housing of the Future
  exhibits (quests 9159 and 9160, GitHub #3317), Toric's books and schedule (6604), the Radiant soldiers of quest 6649,
  the statues of Illium's Luminous Gardens, the Explorers Union's exhibits in Sylvan Glade, the dead owners of the
  flamethrower (quests 5530 and 5717).

  The client has the panels as rows of its StoryPanel table (the text, the window, how long it stays and its style); a
  record whose `story_panel` is null has a text without a row; how it is shown is read from a recording
  of the object or of its twin. A record with `only_on_quest` shows its panel only to a player who has one of its `quests`
  accepted or achieved. No
  client table says which object opens which row, so the pairs are data of ours:
  `apps/bezgelor_data/priv/data/designed_object_panels.json`, one record per object with its `provenance` and `basis`
  (docs/design/designed-values.md, "Objects that show a text").

  `BezgelorWorld.Script.Registry` binds `BezgelorWorld.Scripts.ObjectPanels` to every object of the file.
  """

  require Logger

  @file_name "designed_object_panels.json"

  @type panel :: %{
          creature_id: non_neg_integer(),
          story_panel: non_neg_integer() | nil,
          text_id: non_neg_integer(),
          window: non_neg_integer(),
          duration_ms: non_neg_integer(),
          style: non_neg_integer(),
          quests: [non_neg_integer()],
          only_on_quest: boolean(),
          name: String.t(),
          provenance: String.t(),
          basis: String.t()
        }

  @doc "Every object's panel."
  @spec all() :: [panel()]
  def all do
    path = Application.app_dir(:bezgelor_data, Path.join(["priv", "data", @file_name]))

    with {:ok, body} <- File.read(path),
         {:ok, %{"panels" => panels}} when is_list(panels) <- Jason.decode(body) do
      Enum.map(panels, &parse/1)
    else
      error ->
        Logger.warning("[Script] No object panels (#{path}): #{inspect(error)}")
        []
    end
  end

  defp parse(p) do
    %{
      creature_id: p["creature_id"],
      story_panel: p["story_panel"],
      text_id: p["text_id"],
      window: p["window"],
      duration_ms: p["duration_ms"],
      style: p["style"],
      quests: p["quests"] || [],
      only_on_quest: p["only_on_quest"] == true,
      name: p["name"],
      provenance: p["provenance"],
      basis: p["basis"]
    }
  end
end
