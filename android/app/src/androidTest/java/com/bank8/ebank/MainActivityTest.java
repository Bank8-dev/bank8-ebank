// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Patrol's Android entry point for the Dart test suite.
//
// Patrol discovers Dart tests at runtime (`listDartTests`) and runs each one as
// a parameterized JUnit case. Two consequences follow:
//
//   * WITHOUT this class the instrumentation run reports "Total: 0" and exits
//     successfully - a green build that proved nothing. That is the failure mode
//     to watch for if the patrol setup is ever reverted.
//   * the package MUST be the app's namespace (`com.bank8.ebank`); otherwise
//     `MainActivity` does not resolve and the build fails.
//
// The Gradle side (`testInstrumentationRunner` + the orchestrator) lives in
// `android/app/build.gradle.kts`.

package com.bank8.ebank;

import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.junit.runners.Parameterized;
import org.junit.runners.Parameterized.Parameters;

import pl.leancode.patrol.PatrolJUnitRunner;

@RunWith(Parameterized.class)
public class MainActivityTest {
    @Parameters(name = "{0}")
    public static Object[] testCases() {
        PatrolJUnitRunner instrumentation =
                (PatrolJUnitRunner) InstrumentationRegistry.getInstrumentation();
        instrumentation.setUp(MainActivity.class);
        instrumentation.waitForPatrolAppService();
        return instrumentation.listDartTests();
    }

    public MainActivityTest(String dartTestName) {
        this.dartTestName = dartTestName;
    }

    private final String dartTestName;

    @Test
    public void runDartTest() {
        PatrolJUnitRunner instrumentation =
                (PatrolJUnitRunner) InstrumentationRegistry.getInstrumentation();
        instrumentation.runDartTest(dartTestName);
    }
}
