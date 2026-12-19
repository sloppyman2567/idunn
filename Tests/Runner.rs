#[path = "Support/mod.rs"]
mod support;

use machcompat::runner::{RunMode, run_macho};

fn exit_program(exit_code: u16) -> Vec<u8> {
    let code = [
        support::movz_x(0, exit_code),
        support::movz_x(16, 1),
        support::svc(0x80),
    ];
    support::minimal_macho(&code)
}

#[test]
fn runs_minimal_program_with_jit() {
    let bytes = exit_program(42);
    let result = run_macho(&bytes, RunMode::Jit).expect("program should exit cleanly");
    assert_eq!(result.exit_code, 42);
}

#[test]
fn runs_minimal_program_with_interpreter() {
    let bytes = exit_program(7);
    let result = run_macho(&bytes, RunMode::Interpreter).expect("program should exit cleanly");
    assert_eq!(result.exit_code, 7);
}

#[test]
fn interpreter_runs_past_one_budget_slice() {
    // 2^20 iterations of two instructions, about twice the runner's budget.
    let code = [
        support::movz_x_lsl(1, 0x10, 16),
        support::subs_x_imm(1, 1, 1),
        support::b_ne(-1),
        support::movz_x(0, 42),
        support::movz_x(16, 1),
        support::svc(0x80),
    ];
    let bytes = support::minimal_macho(&code);
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let result = run_macho(&bytes, mode).expect("long loop should finish");
        assert_eq!(result.exit_code, 42, "{mode:?}");
    }
}

#[test]
fn returning_from_main_exits_with_its_value() {
    let code = [support::movz_x(0, 42), support::ret()];
    let bytes = support::minimal_macho(&code);
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let result = run_macho(&bytes, mode).expect("main should return cleanly");
        assert_eq!(result.exit_code, 42, "{mode:?}");
    }
}

#[test]
fn reports_unsupported_syscall_at_svc_address() {
    let code = [support::movz_x(16, 2), support::svc(0x80)];
    let bytes = support::minimal_macho(&code);
    let svc_address = support::TEXT_VMADDR + support::CODE_OFFSET + 4;
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let error = run_macho(&bytes, mode).expect_err("unknown syscall must fail");
        assert_eq!(
            error.to_string(),
            format!("unsupported Darwin syscall 2 at pc 0x{svc_address:x}"),
            "{mode:?}"
        );
    }
}
