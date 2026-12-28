#[path = "Support/mod.rs"]
mod support;

use idunn::runner::{RunError, RunMode, run_macho, run_macho_with_args};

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

fn exit_with_current_x0() -> Vec<u32> {
    vec![support::movz_x(16, 1), support::svc(0x80)]
}

#[test]
fn passes_argc_in_x0_and_argv_in_x1() {
    // Exit with argc, then with the first byte of argv[2] and argv[1].
    let cases: [(&[u32], &[&[u8]], i32); 3] = [
        (
            &[support::movz_x(16, 1), support::svc(0x80)],
            &[b"prog", b"one", b"two"],
            3,
        ),
        (
            &[
                support::ldr_x_uimm(2, 1, 16),
                support::ldrb_w_uimm(0, 2, 0),
                support::movz_x(16, 1),
                support::svc(0x80),
            ],
            &[b"prog", b"one", b"two"],
            i32::from(b't'),
        ),
        (
            &[
                support::ldr_x_uimm(2, 1, 8),
                support::ldrb_w_uimm(0, 2, 0),
                support::movz_x(16, 1),
                support::svc(0x80),
            ],
            &[b"prog", b"one", b"two"],
            i32::from(b'o'),
        ),
    ];
    for (code, args, expected) in cases {
        let args: Vec<Vec<u8>> = args.iter().map(|arg| arg.to_vec()).collect();
        let bytes = support::minimal_macho(code);
        for mode in [RunMode::Jit, RunMode::Interpreter] {
            let result =
                run_macho_with_args(&bytes, mode, &args, &[]).expect("program should exit cleanly");
            assert_eq!(result.exit_code, expected, "{mode:?}");
        }
    }
}

#[test]
fn argv_ends_with_null_and_sp_points_at_argc() {
    // Load argv[2] (the NULL terminator) and exit with it.
    let argv_end = [
        support::ldr_x_uimm(0, 1, 16),
        support::movz_x(16, 1),
        support::svc(0x80),
    ];
    let args = vec![b"prog".to_vec(), b"one".to_vec()];
    let result = run_macho_with_args(&support::minimal_macho(&argv_end), RunMode::Jit, &args, &[])
        .expect("program should exit cleanly");
    assert_eq!(result.exit_code, 0);

    // Load argc from [sp].
    let argc_at_sp = [
        support::ldr_x_uimm(0, 31, 0),
        support::movz_x(16, 1),
        support::svc(0x80),
    ];
    let result = run_macho_with_args(
        &support::minimal_macho(&argc_at_sp),
        RunMode::Jit,
        &args,
        &[],
    )
    .expect("program should exit cleanly");
    assert_eq!(result.exit_code, 2);
}

#[test]
fn passes_envp_in_x2_and_apple_in_x3() {
    let read_entry_byte = |base: u32, byte_offset: u32| {
        [
            support::ldr_x_uimm(4, base, 0),
            support::ldrb_w_uimm(0, 4, byte_offset),
            support::movz_x(16, 1),
            support::svc(0x80),
        ]
    };
    let args = vec![b"Kiwi".to_vec()];
    let env = vec![b"Z=1".to_vec()];

    let result = run_macho_with_args(
        &support::minimal_macho(&read_entry_byte(2, 0)),
        RunMode::Jit,
        &args,
        &env,
    )
    .expect("program should exit cleanly");
    assert_eq!(result.exit_code, i32::from(b'Z'));

    // apple[0] is "executable_path=" + the exec path (here argv[0]).
    let result = run_macho_with_args(
        &support::minimal_macho(&read_entry_byte(3, 0)),
        RunMode::Jit,
        &args,
        &env,
    )
    .expect("program should exit cleanly");
    assert_eq!(result.exit_code, i32::from(b'e'));

    let result = run_macho_with_args(
        &support::minimal_macho(&read_entry_byte(3, 16)),
        RunMode::Jit,
        &args,
        &env,
    )
    .expect("program should exit cleanly");
    assert_eq!(result.exit_code, i32::from(b'K'));
}

#[test]
fn rejects_startup_that_does_not_fit_the_stack() {
    let bytes = support::minimal_macho_with_stack(&exit_with_current_x0(), 0x4000);
    let args = vec![vec![b'a'; 0x5000]];
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let error = run_macho_with_args(&bytes, mode, &args, &[])
            .expect_err("startup block must not fit a one-page stack");
        assert!(
            matches!(
                error,
                RunError::StartupTooLarge {
                    stack_size: 0x4000,
                    ..
                }
            ),
            "{mode:?}: {error}"
        );
    }
}

#[test]
fn rejects_nul_in_startup_strings() {
    let bytes = support::minimal_macho(&exit_with_current_x0());
    let args = vec![b"pro\0gram".to_vec()];
    let error = run_macho_with_args(&bytes, RunMode::Jit, &args, &[])
        .expect_err("an argument with NUL must fail");
    assert!(matches!(
        error,
        RunError::NulInStartupString { kind: "argument" }
    ));

    let args = vec![b"prog".to_vec()];
    let env = vec![b"A\0=1".to_vec()];
    let error = run_macho_with_args(&bytes, RunMode::Jit, &args, &env)
        .expect_err("an environment entry with NUL must fail");
    assert!(matches!(
        error,
        RunError::NulInStartupString {
            kind: "environment"
        }
    ));
}

#[test]
fn syscall_error_sets_carry_and_success_clears_it() {
    // read(99, NULL, 1) is EBADF (9) and must set carry.
    let failing = [
        support::movz_x(0, 99),
        support::movz_x(1, 0),
        support::movz_x(2, 1),
        support::movz_x(16, 3),
        support::svc(0x80),
        support::cset_w(0, support::COND_CS),
        support::movz_x(16, 1),
        support::svc(0x80),
    ];
    // close(1) succeeds and must clear carry.
    let succeeding = [
        support::movz_x(0, 1),
        support::movz_x(16, 6),
        support::svc(0x80),
        support::cset_w(0, support::COND_CS),
        support::movz_x(16, 1),
        support::svc(0x80),
    ];
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let result = run_macho(&support::minimal_macho(&failing), mode)
            .expect("program should exit cleanly");
        assert_eq!(result.exit_code, 1, "error carry with {mode:?}");
        let result = run_macho(&support::minimal_macho(&succeeding), mode)
            .expect("program should exit cleanly");
        assert_eq!(result.exit_code, 0, "success carry with {mode:?}");
    }
}

#[test]
fn syscall_error_returns_darwin_errno_and_zeroes_x1() {
    let bad_read = [
        support::movz_x(0, 99),
        support::movz_x(1, 0),
        support::movz_x(2, 1),
        support::movz_x(16, 3),
        support::svc(0x80),
        support::movz_x(16, 1),
        support::svc(0x80),
    ];
    let x1_after = [
        support::movz_x(0, 99),
        support::movz_x(1, 0),
        support::movz_x(2, 1),
        support::movz_x(16, 3),
        support::svc(0x80),
        support::mov_x(0, 1),
        support::movz_x(16, 1),
        support::svc(0x80),
    ];
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let result = run_macho(&support::minimal_macho(&bad_read), mode)
            .expect("program should exit cleanly");
        assert_eq!(result.exit_code, 9, "EBADF with {mode:?}");
        let result = run_macho(&support::minimal_macho(&x1_after), mode)
            .expect("program should exit cleanly");
        assert_eq!(result.exit_code, 0, "x1 is zero with {mode:?}");
    }
}

#[test]
fn syscall_keeps_n_z_v_and_clears_carry() {
    // subs 5 - 5 sets Z and C; close(1) clears only C (xnu arm64 return).
    let code = [
        support::movz_x(0, 5),
        support::subs_x_imm(0, 0, 5),
        support::movz_x(0, 1),
        support::movz_x(16, 6),
        support::svc(0x80),
        support::cset_w(0, support::COND_EQ),
        support::movz_x(16, 1),
        support::svc(0x80),
    ];
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let result =
            run_macho(&support::minimal_macho(&code), mode).expect("program should exit cleanly");
        assert_eq!(result.exit_code, 1, "Z kept with {mode:?}");
    }
}

#[test]
fn new_syscalls_return_expected_results() {
    let exit = [support::movz_x(16, 1), support::svc(0x80)];
    let with_exit = |instructions: &[u32]| {
        let mut code = instructions.to_vec();
        code.extend_from_slice(&exit);
        code
    };
    let cases: Vec<(Vec<u32>, i32)> = vec![
        // dup(99) -> EBADF.
        (
            with_exit(&[
                support::movz_x(0, 99),
                support::movz_x(16, 41),
                support::svc(0x80),
            ]),
            9,
        ),
        // dup2(99, 1) -> EBADF.
        (
            with_exit(&[
                support::movz_x(0, 99),
                support::movz_x(1, 1),
                support::movz_x(16, 90),
                support::svc(0x80),
            ]),
            9,
        ),
        // dup2(1, OPEN_MAX) -> EBADF.
        (
            with_exit(&[
                support::movz_x(0, 1),
                support::movz_x(1, 10240),
                support::movz_x(16, 90),
                support::svc(0x80),
            ]),
            9,
        ),
        // dup2(1, 1) returns 1.
        (
            with_exit(&[
                support::movz_x(0, 1),
                support::movz_x(1, 1),
                support::movz_x(16, 90),
                support::svc(0x80),
            ]),
            1,
        ),
        // lseek(99, 0, SEEK_SET) -> EBADF.
        (
            with_exit(&[
                support::movz_x(0, 99),
                support::movz_x(1, 0),
                support::movz_x(2, 0),
                support::movz_x(16, 199),
                support::svc(0x80),
            ]),
            9,
        ),
        // unlink(NULL) -> EFAULT.
        (
            with_exit(&[
                support::movz_x(0, 0),
                support::movz_x(16, 10),
                support::svc(0x80),
            ]),
            14,
        ),
    ];
    for (code, expected) in cases {
        for mode in [RunMode::Jit, RunMode::Interpreter] {
            let result = run_macho(&support::minimal_macho(&code), mode)
                .expect("program should exit cleanly");
            assert_eq!(result.exit_code, expected, "{mode:?}");
        }
    }
}

#[test]
fn pipe_returns_two_descriptors_in_x0_and_x1() {
    let exit_x1 = [
        support::movz_x(16, 42),
        support::svc(0x80),
        support::mov_x(0, 1),
        support::movz_x(16, 1),
        support::svc(0x80),
    ];
    let exit_x0 = [
        support::movz_x(16, 42),
        support::svc(0x80),
        support::movz_x(16, 1),
        support::svc(0x80),
    ];
    let carry_after_pipe = [
        support::movz_x(16, 42),
        support::svc(0x80),
        support::cset_w(0, support::COND_CS),
        support::movz_x(16, 1),
        support::svc(0x80),
    ];
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let result = run_macho(&support::minimal_macho(&exit_x1), mode)
            .expect("program should exit cleanly");
        assert_eq!(result.exit_code, 4, "x1 write fd with {mode:?}");
        let result = run_macho(&support::minimal_macho(&exit_x0), mode)
            .expect("program should exit cleanly");
        assert_eq!(result.exit_code, 3, "x0 read fd with {mode:?}");
        let result = run_macho(&support::minimal_macho(&carry_after_pipe), mode)
            .expect("program should exit cleanly");
        assert_eq!(result.exit_code, 0, "carry clear with {mode:?}");
    }
}

#[test]
fn reports_unsupported_syscall_at_svc_address() {
    let code = [support::movz_x(16, 8), support::svc(0x80)];
    let bytes = support::minimal_macho(&code);
    let svc_address = support::TEXT_VMADDR + support::CODE_OFFSET + 4;
    for mode in [RunMode::Jit, RunMode::Interpreter] {
        let error = run_macho(&bytes, mode).expect_err("unknown syscall must fail");
        assert_eq!(
            error.to_string(),
            format!("unsupported Darwin syscall 8 at pc 0x{svc_address:x}"),
            "{mode:?}"
        );
    }
}
