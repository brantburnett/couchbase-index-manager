import { mkdtempSync, rmSync, writeFileSync } from 'fs';
import { tmpdir } from 'os';
import { join } from 'path';
import { IndexManager } from './index-manager';
import { Logger } from './options';
import { Validator } from './validator';

const nullLogger: Logger = {
    log: () => { /* null logger */ },
    error: () => { /* null logger */ },
    warn: () => { /* null logger */ },
    info: () => { /* null logger */ },
    debug: () => { /* null logger */ }
};

describe('execute', function() {
    let dir: string;

    beforeEach(function() {
        dir = mkdtempSync(join(tmpdir(), 'cbim-validator-'));
        writeFileSync(join(dir, 'indexes.yaml'), [
            'name: newIndex',
            'index_key:',
            '- new',
            '---',
            'name: oldIndex',
            'lifecycle:',
            '  drop: true',
        ].join('\n'));
    });

    afterEach(function() {
        rmSync(dir, { recursive: true, force: true });
    });

    it('skips syntax validation for dropped indexes', async function() {
        const getQueryPlan = jest.fn().mockResolvedValue({ keys: [{ expr: '`new`' }] });
        const manager = { bucketName: 'test', getQueryPlan } as unknown as IndexManager;

        const validator = new Validator(dir, { logger: nullLogger });
        await validator.execute(manager);

        expect(getQueryPlan).toHaveBeenCalledTimes(1);
        expect(getQueryPlan.mock.calls[0][0]).toContain('`__cbim_validate`');
    });

    it('wraps syntax errors', async function() {
        const cause = new Error('parsing failure');
        const getQueryPlan = jest.fn().mockRejectedValue(cause);
        const manager = { bucketName: 'test', getQueryPlan } as unknown as IndexManager;

        const validator = new Validator(dir, { logger: nullLogger });

        await expect(validator.execute(manager)).rejects.toMatchObject({
            message: 'Invalid index definition for newIndex: parsing failure',
            cause,
        });
    });
});
