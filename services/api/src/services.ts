import { Accountant, httpDesk, type DeskClient } from "./accountant.ts";
import { Auth } from "./auth.ts";
import { Bank } from "./bank.ts";
import { config } from "./config.ts";
import { openDb, type Db } from "./db.ts";
import { Google } from "./google.ts";
import { Jobs } from "./jobs.ts";
import { ReceiptStore } from "./receipts.ts";
import { RecordStore } from "./records.ts";

export type Services = {
  db: Db;
  records: RecordStore;
  receipts: ReceiptStore;
  jobs: Jobs;
  auth: Auth;
  accountant: Accountant;
  google: Google;
  bank: Bank;
  desk: DeskClient;
};

export function createServices(opts: { dbPath?: string; dataDir?: string; desk?: DeskClient; fetcher?: typeof fetch } = {}): Services {
  const db = openDb(opts.dbPath);
  const records = new RecordStore(db);
  const receipts = new ReceiptStore(db, opts.dataDir ?? config.dataDir);
  const jobs = new Jobs(db);
  const auth = new Auth(db);
  const desk = opts.desk ?? httpDesk();
  const accountant = new Accountant(records, receipts, jobs, desk);
  const google = new Google(db, records, jobs, opts.fetcher);
  const bank = new Bank(db, records);
  return { db, records, receipts, jobs, auth, accountant, google, bank, desk };
}
