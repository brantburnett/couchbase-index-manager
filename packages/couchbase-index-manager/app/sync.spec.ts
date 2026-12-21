import { mkdtempSync, rmSync, writeFileSync } from 'fs';
import { tmpdir } from 'os';
import { join } from 'path';
import { CouchbaseIndex, IndexManager } from './index-manager';
import { Logger, SyncOptions } from './options';
import { CreateIndexMutation, DropIndexMutation, IndexMutation, Plan } from './plan';
import { Sync } from './sync';

const nullLogger: Logger = {
    log: () => { /* null logger */ },
    error: () => { /* null logger */ },
    warn: () => { /* null logger */ },
    info: () => { /* null logger */ },
    debug: () => { /* null logger */ }
};

function syncOptions(overrides?: Partial<SyncOptions>): SyncOptions {
    return {
        interactive: false,
        confirmSync: () => Promise.resolve(true),
        dryRun: true,
        safe: false,
        buildTimeout: 0,
        logger: nullLogger,
        ...overrides,
    };
}

const existingIndex: CouchbaseIndex = {
    id: 'abc',
    name: 'oldIndex',
    scope: '_default',
    collection: '_default',
    index_key: ['`old`'],
    state: 'online',
    using: 'gsi',
    num_replica: 0,
    num_partition: 1,
    nodes: ['node1:8091'],
    retain_deleted_xattr: false,
};

const MockManager = jest.fn(() => ({
    bucketName: 'test',
    isSecure: false,
    getIndexes: jest.fn().mockResolvedValue([existingIndex]),
    getClusterVersion: jest.fn().mockResolvedValue({ major: 8, minor: 0 }),
    getQueryPlan: jest.fn().mockResolvedValue({ keys: [{ expr: '`new`' }] }),
} as unknown as IndexManager));

function getMutations(plan: Plan): IndexMutation[] {
    return (plan as unknown as { mutations: IndexMutation[][] }).mutations.flat();
}

describe('createPlan', function() {
    let dir: string;

    beforeEach(function() {
        dir = mkdtempSync(join(tmpdir(), 'cbim-sync-'));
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

    it('includes drops when not safe', async function() {
        const sync = new Sync(new MockManager(), dir, syncOptions());

        const mutations = getMutations(await sync.createPlan());

        expect(mutations).toHaveLength(2);
        expect(mutations).toSatisfyAny((m: IndexMutation) => m instanceof CreateIndexMutation && m.name === 'newIndex');
        expect(mutations).toSatisfyAny((m: IndexMutation) => m instanceof DropIndexMutation && m.name === 'oldIndex');
    });

    it('excludes drops when safe', async function() {
        const sync = new Sync(new MockManager(), dir, syncOptions({ safe: true }));

        const mutations = getMutations(await sync.createPlan());

        expect(mutations).toHaveLength(1);
        expect(mutations[0]).toBeInstanceOf(CreateIndexMutation);
        expect(mutations[0].name).toBe('newIndex');
    });
});

describe('constructor', function() {
    it('accepts a single path string', function() {
        const sync = new Sync(new MockManager(), '/some/path', syncOptions());

        expect((sync as unknown as { paths: string[] }).paths).toEqual(['/some/path']);
    });

    it('accepts an array of paths', function() {
        const sync = new Sync(new MockManager(), ['/a', '/b'], syncOptions());

        expect((sync as unknown as { paths: string[] }).paths).toEqual(['/a', '/b']);
    });
});
