-- Deliberately invalid VHDL: used only by the runner self-test
-- (neg_compile_error) to prove that compile errors fail the run.
entity tb_neg_assert is
end entity tb_neg_assert

architecture sim of tb_neg_assert is
begin
end architecture sim;
