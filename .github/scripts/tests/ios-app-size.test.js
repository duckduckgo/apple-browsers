const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const { mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } = require('node:fs');
const { tmpdir } = require('node:os');
const path = require('node:path');
const { test } = require('node:test');
const { alertThresholdBytes, cacheIdentity, compareSizeReports, measureApp, reportSizeComparison } = require('../ios-app-size.js');

const mainSha = 'a'.repeat(40);
const prSha = 'b'.repeat(40);
const build = {
    configuration: 'Release',
    sdk: 'iphoneos',
    sdkBuild: '24A1',
    xcode: 'Xcode 27.0\nBuild version 18A1',
    architectures: ['arm64'],
};

function tempDirectory(t) {
    const directory = mkdtempSync(path.join(tmpdir(), 'ios-app-size-'));
    t.after(() => rmSync(directory, { recursive: true, force: true }));
    return directory;
}

function report(sha, overrides = {}) {
    return { schemaVersion: 1, sha, build, bundleBytes: 50_000_000, executableBytes: 25_000_000, ...overrides };
}

function comparisonEnvironment(t, { current = report(prSha), baseline = report(mainSha), threshold = '1024' } = {}) {
    const directory = tempDirectory(t);
    const baselinePath = path.join(directory, 'baseline.json');
    if (baseline) writeFileSync(baselinePath, JSON.stringify(baseline));
    return {
        SIZE_REPORT: JSON.stringify(current),
        BASELINE_PATH: baselinePath,
        BASE_SHA: mainSha,
        IOS_SIZE_ALERT_KB: threshold,
        GITHUB_STEP_SUMMARY: path.join(directory, 'summary.md'),
        GITHUB_OUTPUT: path.join(directory, 'outputs.txt'),
    };
}

test('counts regular files in the bundle and counts the main executable separately', t => {
    const directory = tempDirectory(t);
    const appPath = path.join(directory, 'App.app');
    const frameworkPath = path.join(appPath, 'Frameworks', 'Example.framework');
    const extensionPath = path.join(appPath, 'PlugIns', 'Share.appex');
    mkdirSync(frameworkPath, { recursive: true });
    mkdirSync(extensionPath, { recursive: true });
    writeFileSync(path.join(appPath, 'Executable'), Buffer.alloc(12));
    writeFileSync(path.join(appPath, 'Resource'), Buffer.alloc(8));
    writeFileSync(path.join(frameworkPath, 'Example'), Buffer.alloc(16));
    writeFileSync(path.join(extensionPath, 'Share'), Buffer.alloc(21));
    writeFileSync(path.join(directory, 'External'), Buffer.alloc(24));
    symlinkSync(frameworkPath, path.join(appPath, 'FrameworkAlias'));
    symlinkSync(path.join(directory, 'External'), path.join(appPath, 'ExternalAlias'));

    assert.deepEqual(measureApp({ appPath, executableName: 'Executable', sha: mainSha, build }), {
        schemaVersion: 1,
        sha: mainSha,
        build,
        bundleBytes: 57,
        executableBytes: 12,
    });
    assert.throws(() => measureApp({ appPath, executableName: '../External', sha: mainSha, build }), /Invalid CFBundleExecutable/);
    assert.throws(() => measureApp({ appPath, executableName: 'ExternalAlias', sha: mainSha, build }), /regular app executable/);
});

test('uses a consistent cache identity for the target, build tools and architecture', () => {
    assert.equal(cacheIdentity(build), cacheIdentity({ ...build }));
    for (const change of [
        { configuration: 'Debug' },
        { sdk: 'iphonesimulator' },
        { sdkBuild: '24A2' },
        { xcode: 'Xcode 27.1\nBuild version 18B1' },
        { architectures: ['arm64e'] },
    ]) {
        assert.notEqual(cacheIdentity(build), cacheIdentity({ ...build, ...change }));
    }
});

test('requires the exact tested base SHA and a comparable build', () => {
    const current = report(prSha);
    for (const baseline of [undefined, report(prSha), report(mainSha, { bundleBytes: -1 }), report(mainSha, { executableBytes: 0 })]) {
        assert.match(compareSizeReports(current, baseline, mainSha).unavailable, /No valid cached measurement/);
    }
    const mismatched = report(mainSha, { build: { ...build, sdkBuild: '24A2' } });
    assert.match(compareSizeReports(current, mismatched, mainSha).unavailable, /different build configuration or toolchain/);
    assert.throws(() => compareSizeReports(report(prSha, { bundleBytes: 0 }), undefined, mainSha), /Invalid iOS app size report/);
});

test('uses decimal KB and treats an unset or invalid threshold as disabled', () => {
    assert.equal(alertThresholdBytes('1024'), 1_024_000);
    for (const value of [undefined, '', '0', '-1', '1.5', '1e3', 'one', '9007199254740991']) {
        assert.equal(alertThresholdBytes(value), undefined);
    }
});

test('alerts at and above the threshold and reports both signed size changes', t => {
    for (const [bundleChange, expected] of [[-5, false], [0, false], [1_023_999, false], [1_024_000, true], [1_024_001, true]]) {
        const current = report(prSha, { bundleBytes: 50_000_000 + bundleChange, executableBytes: 24_999_999 });
        const env = comparisonEnvironment(t, { current });
        const result = reportSizeComparison(env);
        assert.equal(result.comparison_valid, true);
        assert.equal(result.warnings_enabled, true);
        assert.equal(result.alert, expected);
        assert.match(result.comment, new RegExp(prSha));
        assert.match(result.comment, new RegExp(mainSha));
        assert.match(result.comment, /Main executable \| 25,000,000 \| 24,999,999 \| -1 /);
        assert.equal(readFileSync(env.GITHUB_STEP_SUMMARY, 'utf8'), `## iOS app size\n\n${result.comment}\n`);
    }
});

test('writes an absolute size summary when the expected baseline has not been cached', t => {
    const env = comparisonEnvironment(t, { baseline: null });
    assert.deepEqual(reportSizeComparison(env), {
        comparison_valid: false,
        warnings_enabled: true,
        alert: false,
        comment: '',
    });
    const summary = readFileSync(env.GITHUB_STEP_SUMMARY, 'utf8');
    assert.match(summary, /App bundle: 50,000,000 bytes/);
    assert.match(summary, /No valid cached measurement/);
});

test('still compares sizes when warnings are disabled', t => {
    const current = report(prSha, { bundleBytes: 100_000_000 });
    const result = reportSizeComparison(comparisonEnvironment(t, { current, threshold: '' }));
    assert.equal(result.comparison_valid, true);
    assert.equal(result.warnings_enabled, false);
    assert.equal(result.alert, false);
    assert.match(result.comment, /App bundle \| 50,000,000 \| 100,000,000 \| \+50,000,000 \| \+100\.00%/);
});

test('writes the validated Markdown as a multiline GitHub output', t => {
    const current = report(prSha, { bundleBytes: 100_000_000 });
    const env = comparisonEnvironment(t, { current });
    execFileSync(process.execPath, [require.resolve('../ios-app-size.js'), 'compare'], { env: { ...process.env, ...env } });

    const outputs = readFileSync(env.GITHUB_OUTPUT, 'utf8');
    assert.match(outputs, /^comparison_valid=true\nwarnings_enabled=true\nalert=true\n/);
    assert.match(outputs, /^comment<<(.+)\nDevice Release build[\s\S]+\n\1$/m);
});
