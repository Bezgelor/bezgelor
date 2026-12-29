defmodule BezgelorWorld.Quest.TempleCircuit do
  @moduledoc """
  The circuit of "The Sunken Temple" (Quest2 6794): which use of a piece counts for its hidden step 11509, and which piece
  each connecting part is lit with.

  The pieces are the eight Circuit Controllers (31416, 31558) and the Circuit Energizer (31518), the units of
  `ObjectiveRules.designed_use_units/1`. The client offers the energizer at a progress of 4 and at no other (its
  `prerequisiteIdAnimState` 19530), so it counts only then, and a controller does not: a fifth controller would leave the
  energizer without its use and the circuit without its ninth piece. A piece that is lit counts no second time.

  The connecting parts (31553, 31554, 47800) are drawn lit by the same condition as the controllers, the unit's own bit of
  11509 (prerequisite 11375), and the captured data gives them all index 0. In a recording of the live game
  (youtube.com/watch?v=jI__2rhHVUw at 2:28:03 to 2:28:50) each repair lights the line up to the next piece, so a part has the
  index of the piece before it.
  """

  import Bitwise

  @quest 6794
  @circuit 11_509
  @generator_index 1
  @circuit_index 4
  @pieces 9
  @energizer 31_518
  @energizer_at 4
  @accepted 1

  # A part, by its creature and its captured spawn id (the ids are not unique in a world) => the spawn id of the piece before
  # it (0: the designed controller by the generator, which has no id), from the generator to the tower.
  @parts %{
    {31_553, 2117} => 0,
    {31_554, 2122} => 2040,
    {47_800, 4423} => 2038,
    {31_553, 2118} => 2038,
    {31_553, 2116} => 2100,
    {31_553, 2119} => 2127,
    {31_554, 2121} => 2126,
    {47_800, 4424} => 2128,
    {31_553, 2120} => 2128
  }

  @doc "The hidden step that counts the pieces."
  @spec objective() :: non_neg_integer()
  def objective, do: @circuit

  @doc "Does the use of `creature_id` with checklist index `bit` count for `objective` of `quest`? True for any other step."
  @spec counts?(map(), map(), non_neg_integer(), term()) :: boolean()
  def counts?(%{id: @circuit}, quest, creature_id, bit) do
    lit = quest |> Map.get(:checklist, %{}) |> Map.get(@circuit_index, 0)

    creature_id == @energizer == (Enum.at(quest.objectives, @circuit_index) == @energizer_at) and
      not (bit in 0..31 and (lit &&& 1 <<< bit) != 0)
  end

  def counts?(_objective, _quest, _creature_id, _bit), do: true

  @doc "The spawn id of the piece a connecting part is lit with, 0 for the piece without one, nil for any other spawn."
  @spec piece_of(map()) :: non_neg_integer() | nil
  def piece_of(spawn_def),
    do: Map.get(@parts, {Map.get(spawn_def, :creature_id), Map.get(spawn_def, :id)})

  @doc """
  A log saved before the pieces were counted: its first controller powered the generator (11491), and 11509 stayed empty, so
  the last step, which waits for it, could not be done. The generator done means that the circuit is. "Enter the
  Transporter" (11518) was done at the door on the lake bed: with the Bohemoth alive it is open again, so it leads the
  player to the pad.
  """
  @spec mend([non_neg_integer()], non_neg_integer(), non_neg_integer()) :: [non_neg_integer()]
  def mend(progress, @quest, @accepted) do
    if Enum.at(progress, @generator_index, 0) >= 1 and Enum.at(progress, @circuit_index, 0) < @pieces,
      do: progress |> List.replace_at(@circuit_index, @pieces) |> ride_again(),
      else: progress
  end

  def mend(progress, _quest_id, _state), do: progress

  defp ride_again([terminal, generator, 1, 0 | rest]), do: [terminal, generator, 0, 0 | rest]
  defp ride_again(progress), do: progress
end
