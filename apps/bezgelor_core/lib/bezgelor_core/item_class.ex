defmodule BezgelorCore.ItemClass do
  @moduledoc "Which classes an item is for: Item2 classRequired is a mask, bit (class id - 1); 0 is every class."
  import Bitwise
  @classes [1, 2, 3, 4, 5, 7]

  @spec allows?(non_neg_integer() | nil, integer() | nil) :: boolean()
  def allows?(mask, _class) when mask in [0, nil], do: true
  def allows?(mask, class) when is_integer(class) and class > 0, do: (mask &&& 1 <<< (class - 1)) != 0
  def allows?(_mask, _class), do: false

  @doc "The class ids a mask names, in id order."
  @spec classes(non_neg_integer() | nil) :: [pos_integer()]
  def classes(mask), do: Enum.filter(@classes, &(mask not in [0, nil] and allows?(mask, &1)))
end
