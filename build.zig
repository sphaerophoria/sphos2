const std = @import("std");

pub fn build(b: *std.Build) !void {
    const optimize = b.standardOptimizeOption(.{});

    const sphtud = b.createModule(.{
        .optimize = optimize,
        .root_source_file = b.path("sphtud/src/sphtud.zig"),
    });

    const Target = std.Target.x86;
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .x86_64,
        .os_tag = .freestanding,
        .abi = .none,
        // We use software float because we are disabling all SIMD stuff
        .cpu_features_add = Target.featureSet(&.{.soft_float}),
        // Disable all SIMD related stuff because SIMD are problematic in kernel
        .cpu_features_sub = Target.featureSet(&.{ .avx, .avx2, .sse, .sse2, .mmx }),
    });

    const x86_64_linux = b.resolveTargetQuery(.{
        .cpu_arch = .x86_64,
        .os_tag = .linux,
        .abi = .gnu,
    });

    //const x64_freestanding = b.resolveTargetQuery(.{
    //    .cpu_arch = .x86_64,
    //    .os_tag = .freestanding,
    //    .abi = .none,
    //});

    //const bootstrap = b.addExecutable(.{
    //    .name = "bootstrap.elf",
    //    .root_module = b.createModule(.{
    //        .root_source_file = b.path("src/bootstrap.zig"),
    //        .target = target,
    //        .optimize = optimize,
    //    }),
    //});
    //bootstrap.entry = .{ .symbol_name = "entry" };
    //bootstrap.setLinkerScript(b.path("src/bootstrap/bootstrap.ld"));
    //b.installArtifact(bootstrap);
    //

    const asm_constant_gen = b.addExecutable(.{
        .name = "gen_start_contstants",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/kernel/asm_constant_gen.zig"),
            .optimize = .Debug,
            .target = b.graph.host,
        }),
    });

    const run_asm_constant_gen = b.addRunArtifact(asm_constant_gen);
    const constants = run_asm_constant_gen.captureStdOut(.{
        .basename = "constants.s",
    });

    const bootstrap_validator = b.addExecutable(.{
        .name = "bootstrap_validator",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/bootstrap/validator.zig"),
            .target = b.graph.host,
            .optimize = optimize,
        }),
    });
    b.installArtifact(bootstrap_validator);

    //const bs_validator_run = b.addRunArtifact(bootstrap_validator);
    //bs_validator_run.addFileArg(bootstrap.getEmittedBin());
    //b.getInstallStep().dependOn(&bs_validator_run.step);

    const bootstrap_test_loader = b.addExecutable(.{
        .name = "bootstrap_loader",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/bootstrap/bootstrap_loader.zig"),
            .target = x86_64_linux,
            .optimize = optimize,
        }),
    });
    bootstrap_test_loader.use_llvm = true;
    b.installArtifact(bootstrap_test_loader);

    const kernel = b.addExecutable(.{
        .name = "kernel.elf",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/kernel.zig"),
            .target = target,
            .optimize = optimize,
            .code_model = .kernel,
        }),
    });
    kernel.root_module.code_model = .kernel;
    kernel.root_module.addImport("sphtud", sphtud);
    kernel.root_module.addAssemblyFile(b.path("src/kernel/start.s"));
    kernel.use_llvm = true;
    kernel.root_module.addIncludePath(constants.dirname());
    kernel.setLinkerScript(b.path("src/kernel/linker.ld"));
    b.installArtifact(kernel);

    const make_kernel32 = b.addSystemCommand(
        &.{"objcopy", "-O", "elf32-i386"},
    );
    make_kernel32.addFileArg(kernel.getEmittedBin());
    const kernel32 = make_kernel32.addOutputFileArg("kernel32.elf");
    const install_k32 = b.addInstallFile(kernel32, "bin/kernel32.elf");
    b.getInstallStep().dependOn(&install_k32.step);

    const kernel_path = kernel.getEmittedBin();
    const qemu_cmd = b.addSystemCommand(&[_][]const u8{
        // zig fmt: off
        "qemu-system-x86_64",
        "-m", "1G",
        "-serial", "stdio",
    });
    // zig fmt: on
    qemu_cmd.addArg("-kernel");
    qemu_cmd.addFileArg(kernel_path);
    qemu_cmd.step.dependOn(b.getInstallStep());

    const run_cmd = b.addRunArtifact(kernel);
    run_cmd.step.dependOn(&qemu_cmd.step);
    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    const run_step = b.step("run", "Run kernel with qemu");
    run_step.dependOn(&run_cmd.step);
}
