defmodule BezgelorData.CreatureRespawns do
  @moduledoc """
  Creature2 id => respawn delay (ms), from `priv/data/creature_respawns.json`. The delays are
  a contributor's, from retail captures we have not seen (priv/provenance.json); those of 20305,
  20306 and 58829 are read from recordings, and that of 33721 is chosen. A creature
  without an entry has none. Read once.

  The delay of the Freebot Miner 59261 is chosen too, between two looks of a recording, and that of the Loftite
  Crystal 28229, above the 85 s after which a recording still shows one gone.
  That of the Defiled Protector 41884 is chosen (quest 8604).
  """

  @file_name "creature_respawns.json"

  @doc "The delay (ms) of a Creature2 id, or nil."
  @spec get(non_neg_integer() | nil) :: pos_integer() | nil
  def get(creature_id), do: Map.get(all(), creature_id)

  @doc "Every entry."
  @spec all() :: %{non_neg_integer() => pos_integer()}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        all = load()
        :persistent_term.put({__MODULE__, :all}, all)
        all

      all ->
        all
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, %{"creature_respawns" => rows}} <- Jason.decode(body) do
      for {id, ms} <- rows, {creature, ""} <- [Integer.parse(id)], is_integer(ms) and ms > 0, into: %{}, do: {creature, ms}
    else
      _ -> %{}
    end
  end
end
