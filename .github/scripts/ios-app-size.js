const { execFileSync } = require('node:child_process');
const { createHash, randomUUID } = require('node:crypto');
const { appendFileSync, lstatSync, readFileSync, readdirSync } = require('node:fs');
const path = require('node:path');

const schemaVersion = 1;
const fullSha = /^[a-f0-9]{40}$/;
const numberFormatter = new Intl.NumberFormat('en-US');

function cacheIdentity(build) {
    const { configuration, sdk, sdkBuild, xcode, architectures } = build;
    return createHash('sha256')
        .update(JSON.stringify([configuration, sdk, sdkBuild, xcode, architectures]))
        .digest('hex');
}

function bundleSize(directory) {
    let bytes = 0;
    for (const entry of readdirSync(directory, { withFileTypes: true })) {
        const entryPath = path.join(directory, entry.name);
        if (entry.isDirectory()) {
            bytes += bundleSize(entryPath);
        } else if (entry.isFile()) {
            bytes += lstatSync(entryPath).size;
        }
    }
    return bytes;
}

function executablePath(appPath, executableName) {
    if (!executableName || path.basename(executableName) !== executableName) {
        throw new Error('Invalid CFBundleExecutable in the iOS app bundle.');
    }
    return path.join(appPath, executableName);
}

function measureApp({ appPath, executableName, sha, build }) {
    if (!lstatSync(appPath).isDirectory()) {
        throw new Error('Expected an iOS app bundle directory.');
    }
    const executable = lstatSync(executablePath(appPath, executableName));
    if (!executable.isFile()) {
        throw new Error('Expected a regular app executable file.');
    }

    const report = {
        schemaVersion,
        sha,
        build,
        bundleBytes: bundleSize(appPath),
        executableBytes: executable.size,
    };
    if (!isSizeReport(report)) {
        throw new Error('Invalid device Release app size report.');
    }
    return report;
}

function isSizeReport(report) {
    if (!report || report.schemaVersion !== schemaVersion || typeof report.sha !== 'string' || !fullSha.test(report.sha)) {
        return false;
    }
    const build = report.build;
    return build?.configuration === 'Release' &&
        build.sdk === 'iphoneos' &&
        typeof build.sdkBuild === 'string' && Boolean(build.sdkBuild.trim()) &&
        typeof build.xcode === 'string' && Boolean(build.xcode.trim()) &&
        Array.isArray(build.architectures) && build.architectures.length > 0 &&
        build.architectures.every(arch => typeof arch === 'string' && /^[a-z0-9_]+$/.test(arch)) &&
        Number.isSafeInteger(report.executableBytes) && report.executableBytes > 0 &&
        Number.isSafeInteger(report.bundleBytes) && report.bundleBytes >= report.executableBytes;
}

function alertThresholdBytes(value) {
    const threshold = String(value ?? '').trim();
    if (!/^\d+$/.test(threshold)) {
        return undefined;
    }
    const bytes = Number(threshold) * 1_000;
    return Number.isSafeInteger(bytes) && bytes > 0 ? bytes : undefined;
}

function compareSizeReports(report, baseline, baseSha) {
    if (!isSizeReport(report)) {
        throw new Error('Invalid iOS app size report for the current build.');
    }
    if (!isSizeReport(baseline) || baseline.sha !== baseSha) {
        return { unavailable: 'No valid cached measurement for the tested base commit.' };
    }
    if (cacheIdentity(report.build) !== cacheIdentity(baseline.build)) {
        return { unavailable: 'The cached measurement uses a different build configuration or toolchain.' };
    }
    return {
        baseline,
        bundleChange: report.bundleBytes - baseline.bundleBytes,
        executableChange: report.executableBytes - baseline.executableBytes,
    };
}

function signed(number, formatted) {
    return number > 0 ? `+${formatted}` : formatted;
}

function comparisonRow(label, current, baseline, delta) {
    const percent = (delta / baseline) * 100;
    return `| ${label} | ${numberFormatter.format(baseline)} | ${numberFormatter.format(current)} | ` +
        `${signed(delta, numberFormatter.format(delta))} | ${signed(percent, percent.toFixed(2))}% |`;
}

function comparisonMarkdown(report, comparison) {
    const { baseline, bundleChange, executableChange } = comparison;
    return [
        `Device Release build \`${report.sha}\` compared with base \`${baseline.sha}\`.`,
        '',
        '| Measurement | Base bytes | PR bytes | Change in bytes | Change |',
        '| --- | ---: | ---: | ---: | ---: |',
        comparisonRow('App bundle', report.bundleBytes, baseline.bundleBytes, bundleChange),
        comparisonRow('Main executable', report.executableBytes, baseline.executableBytes, executableChange),
    ].join('\n');
}

function commandOutput(command, args) {
    return execFileSync(command, args, { encoding: 'utf8' }).trim();
}

function measureDeviceBuild(appPath) {
    const executableName = commandOutput('plutil', [
        '-extract', 'CFBundleExecutable', 'raw', '-o', '-', path.join(appPath, 'Info.plist'),
    ]);
    const architectures = commandOutput('xcrun', ['lipo', '-archs', executablePath(appPath, executableName)]);
    return measureApp({
        appPath,
        executableName,
        sha: commandOutput('git', ['rev-parse', 'HEAD']),
        build: {
            configuration: 'Release',
            sdk: 'iphoneos',
            sdkBuild: commandOutput('xcrun', ['--sdk', 'iphoneos', '--show-sdk-build-version']),
            xcode: commandOutput('xcodebuild', ['-version']),
            architectures: architectures ? architectures.split(/\s+/).sort() : [],
        },
    });
}

function readBaseline(baselinePath) {
    if (baselinePath) {
        try {
            return JSON.parse(readFileSync(baselinePath, 'utf8'));
        } catch (error) {
            if (error.code !== 'ENOENT' && !(error instanceof SyntaxError)) {
                throw error;
            }
        }
    }
    return undefined;
}

function reportSizeComparison(env) {
    const report = JSON.parse(env.SIZE_REPORT);
    const baseSha = fullSha.test(env.BASE_SHA) ? env.BASE_SHA : undefined;
    const comparison = compareSizeReports(report, readBaseline(env.BASELINE_PATH), baseSha);
    const threshold = alertThresholdBytes(env.IOS_SIZE_ALERT_KB);
    const comparisonValid = !comparison.unavailable;
    const alert = comparisonValid && threshold !== undefined && comparison.bundleChange >= threshold;
    const comment = comparisonValid ? comparisonMarkdown(report, comparison) : '';

    let summary = comment;
    if (!comparisonValid) {
        summary = [
            `Device Release build \`${report.sha}\`.`,
            '',
            `- App bundle: ${numberFormatter.format(report.bundleBytes)} bytes`,
            `- Main executable: ${numberFormatter.format(report.executableBytes)} bytes`,
            '',
        ].join('\n');
        if (baseSha) {
            summary += `\nBase commit \`${baseSha}\`. ${comparison.unavailable}\n`;
        } else if (env.BASE_REF) {
            summary += '\nThe tested base commit could not be resolved.\n';
        }
    }
    appendFileSync(env.GITHUB_STEP_SUMMARY, `## iOS app size\n\n${summary}\n`);

    return {
        comparison_valid: comparisonValid,
        warnings_enabled: threshold !== undefined,
        alert,
        comment,
    };
}

function run(mode, ...args) {
    let outputs;
    if (mode === 'measure') {
        const [appPath, baseSha = ''] = args;
        if (baseSha && !fullSha.test(baseSha)) {
            throw new Error('Expected a full base commit SHA.');
        }

        const report = measureDeviceBuild(appPath);
        outputs = {
            report: JSON.stringify(report),
            sha: report.sha,
            cache_identity: cacheIdentity(report.build),
            base_sha: baseSha,
        };
    } else if (mode === 'compare') {
        outputs = reportSizeComparison(process.env);
    } else {
        throw new Error('Expected `measure <app-path> [base-sha]` or `compare`.');
    }
    for (const [key, value] of Object.entries(outputs)) {
        if (key === 'comment' && value) {
            const delimiter = randomUUID();
            appendFileSync(process.env.GITHUB_OUTPUT, `${key}<<${delimiter}\n${value}\n${delimiter}\n`);
        } else {
            appendFileSync(process.env.GITHUB_OUTPUT, `${key}=${value}\n`);
        }
    }
    return outputs;
}

module.exports = { alertThresholdBytes, cacheIdentity, compareSizeReports, measureApp, reportSizeComparison, run };

if (require.main === module) {
    run(...process.argv.slice(2));
}
