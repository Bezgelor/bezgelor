defmodule BezgelorData.AddedCreations do
  @moduledoc """
  The character templates this server accepts beyond the client's CharacterCreation table: two race and class pairs
  the game never had, Chua Stalker (700 to 702) and Draken Engineer (703 to 708). The DRED add-on gives a client's
  own table these nine rows, and the client then sends their ids to create one. A client without the add-on finds no
  row for such an id in its table and sends nothing (WildStar64.exe 0x140024003), so the request says who has it.

  Each is a copy of a Cassian row with another race (faction, class, sex, start, items, cost and experience stay),
  made when it is asked for by id (`BezgelorData.Store.get_character_creation/1`). The rows are in no table and no
  list: `Store.get_all_character_creations/0` has the client's rows alone, so the character list, the bots, the
  starters and the Races page know nothing of them. See docs/design/designed-values.md, "Chua Stalker and Draken
  Engineer".
  """

  require Logger

  @chua 13
  @draken 5

  # id => {the row it copies, its race}: per pair the Novice, Veteran and Level 50 starts; Chua have one sex.
  @added %{
    700 => {480, @chua},
    701 => {352, @chua},
    702 => {553, @chua},
    703 => {479, @draken},
    704 => {482, @draken},
    705 => {351, @draken},
    706 => {354, @draken},
    707 => {552, @draken},
    708 => {555, @draken}
  }
  @ids @added |> Map.keys() |> Enum.sort()

  @doc "The added template `id` as `{id of the row it copies, race}`, or nil for any other id."
  @spec copy_of(term()) :: {pos_integer(), pos_integer()} | nil
  def copy_of(id), do: Map.get(@added, id)

  @doc "The added template `id`, made from the row it copies."
  @spec build(pos_integer(), map()) :: map()
  def build(id, template) do
    {_, race} = Map.fetch!(@added, id)
    %{template | id: id, raceId: race}
  end

  @doc """
  The rows of a loaded table (with `:id`) without the added ids, which a table extracted from a client with the
  add-on has: the server's own are used, with one log line when a row differs from ours. One warning when a row to
  copy is missing: the template that needs it is refused.
  """
  @spec client_rows([map()]) :: [map()]
  def client_rows(rows) do
    {added, client} = Enum.split_with(rows, &is_map_key(@added, &1.id))
    by_id = Map.new(client, &{&1.id, &1})

    missing = for id <- @ids, {template, _} = @added[id], not is_map_key(by_id, template), do: "#{id} (copy of #{template})"

    if client != [] and missing != [],
      do: Logger.warning("[AddedCreations] CharacterCreation lacks rows to copy, refused: #{Enum.join(missing, ", ")}")

    other =
      for row <- Enum.sort_by(added, & &1.id),
          {template, _} = @added[row.id],
          source = by_id[template],
          row != build(row.id, source),
          do: row.id

    if other != [],
      do: Logger.info("[AddedCreations] CharacterCreation rows #{Enum.join(other, ", ")} differ from ours, which are used")

    client
  end
end
