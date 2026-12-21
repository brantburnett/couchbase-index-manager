import { Command, program } from 'commander';
import chalk from 'chalk';
import { ConnectionInfo, ConnectionManager } from 'couchbase-index-manager';
import { Sync } from 'couchbase-index-manager';
import { Validator } from 'couchbase-index-manager';
import { SyncOptions } from 'couchbase-index-manager';
import confirm from '@inquirer/confirm';

// We use require since this file is above our TS base path
// eslint-disable-next-line @typescript-eslint/no-require-imports
const pkg: { version: string } = require('./../package.json');

// Map stack traces back to the TypeScript sources
process.setSourceMapsEnabled(true);

function parseBaseOptions(cmd: Command): { cluster: string, username: string, password: string} {
    return {
        cluster: cmd.getOptionValue('cluster'),
        username: cmd.getOptionValue('username'),
        password: cmd.getOptionValue('password'),
    };
}

function handleAsync(promise: Promise<any>): void {
    promise.catch((err) => {
        // Some errors, such as those from the Couchbase SDK, may not have a stack
        console.error(chalk.redBright(`${err?.stack ?? err}`));

        process.exitCode = 1;
    });
}

/**
 * Presents a confirmation prompt before executing the plan
*/
async function confirmSync(promptText: string): Promise<boolean> {
    return await confirm({
        message: promptText,
    });
}

export function run(): void {
    program
        .version(pkg.version)
        .description('Command-line utility for managing couchbase indexes')
        .option(
            '-c, --cluster <cluster>',
            'Couchbase cluster (i.e. couchbase://...)',
            'couchbase://localhost')
        .option(
            '-u, --username <username>',
            'Couchbase administrator username',
            'Administrator')
        .option(
            '-p, --password <password>',
            'Couchbase administrator password')
        .option(
            '-q, --quiet',
            'Quiet output, only prints errors and warnings',
            false)
        .option(
            '--no-color',
            'Supress color in output',
            false); // Applied automatically by chalk

    const validateCommand = program
        .command('validate <path...>')
        .description('Validates index definition files')
        .option(
            '--validate-syntax <bucket-name>',
            'Connect to Couchbase and fully validate syntax')
        .action(async (path: string, cmd: { validateSyntax?: string }) => {
            const validator = new Validator(path);

            const bucketName = cmd.validateSyntax as string;
            if (bucketName) {
                const connectionInfo: ConnectionInfo = {
                    ...parseBaseOptions(validateCommand.parent!),
                    bucketName: bucketName,
                };

                const connectionManager = new ConnectionManager(connectionInfo);
                await connectionManager.execute((manager) => {
                    return validator.execute(manager);
                });
            } else {
                await validator.execute();
            }
        });

    const syncCommand = program
        .command('sync <bucket> <path...>')
        .description('Synchronize indexes with index definition files')
        .option(
            '-t, --build-timeout <timeout>',
            'Seconds to wait for indexes to complete building (default 5m)',
            // Values which are not a whole number are ignored, falling back to the default
            (value: string, previous: string) => /^\d+$/.test(value) ? value : previous,
            '300')
        .option(
            '-f, --force',
            'Bypass confirmation prompt (automatic if -q or --quiet)',
            false)
        .option(
            '--dry-run',
            'Output planned changes without committing them',
            false)
        .option(
            '--safe',
            'Prevents dropping indexes',
            false)
        .option(
            '--bucket-password <password>',
            'Bucket password for secure buckets on 4.x clusters'
        )
        .action(async (bucketName: string, path: string, cmd: { buildTimeout: string, force: boolean, dryRun: boolean, safe: boolean }) => {
            const connectionInfo: ConnectionInfo = {
                ...parseBaseOptions(syncCommand.parent!),
                bucketName,
            };

            const options: SyncOptions = {
                interactive: true,
                confirmSync: !cmd.force ? confirmSync : () => Promise.resolve(true),
                dryRun: cmd.dryRun,
                safe: cmd.safe,
                buildTimeout: parseInt(cmd.buildTimeout, 10) * 1000,
            };

            if (syncCommand.parent!.getOptionValue('quiet')) {
                options.logger = {
                    ...console,
                    info: () => { /* Suppress info output for quiet */ },
                };

                // Also assume no UI
                options.interactive = false;
            }

            const connectionManager = new ConnectionManager(connectionInfo);
            await connectionManager.execute((manager) => {
                const sync = new Sync(manager, path, options);

                return sync.execute();
            });
        })
        .addHelpText('after', [
            '',
            '  Examples:',
            '',
            '    $ couchbase-index-manager -c couchbase://localhost -u Administrator -p password sync beer-sample ./directory/',
            '    $ couchbase-index-manager -c couchbase://localhost -u Administrator -p password sync beer-sample ./directory/file.yaml',
            '    $ couchbase-index-manager -c couchbase://localhost -u Administrator -p password sync beer-sample ./directory/file.json',
        ].join('\n'));

    handleAsync(program.parseAsync(process.argv));
}
