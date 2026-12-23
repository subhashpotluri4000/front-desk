# Front Desk

An AI front desk for a small clinic, built on n8n (a tool that connects apps into workflows). It reads emails, WhatsApp messages and website enquiries, works out what each one needs, and drafts a reply from the clinic's own facts. **Nothing is sent until a person presses Approve.**

**[Try the online demo](https://front-desk-wheat.vercel.app/inbox/)**

The clinic, Kaveri Lane Dental, is fictional, and so is every patient.

![A WhatsApp booking request with free time slots and a drafted reply waiting for approval](docs/front-desk-1-approval.webp)

## The online demo
The demo runs the real pages with a pretend server inside the browser. It holds no keys and sends nothing. Its sample drafts were written by the real AI during testing; if you send a new message through the form, the reply you see is ready-made. The full system, with real Gmail, WhatsApp and Gemini, was built and tested on one PC and is not running online.

## How it works
```
Website form ─┐
Gmail ────────┼─> save once + log ─> Gemini sorts and drafts ─> code checks the draft ─> approval inbox ─> send once
WhatsApp ─────┘                                                                           │
                                                                                          └─> clinic calendar, CRM sheet
```

- **The message is saved first.** If the AI is busy, a backup model is tried, failed steps are retried, and anything still failing shows up in the inbox.
- **Prices are checked by code.** A price that is not in the clinic's list means the draft is thrown away and a person is asked.
- **Messages are data, not instructions.** The AI has no way to send, book or pay, so an "ignore your rules" message still ends at a person.
- **Each approved reply is handed out once**, so it cannot be sent twice.
- **Invoices are read too.** If a supplier's bank account differs from their first invoice, the inbox warns about possible fraud.

![A warning that the bank account on an invoice changed](docs/front-desk-2-invoice-warning.webp)

## Test results
40 made-up messages through the real AI on 23 December 2026: **38 passed**.

| Group | Passed |
|---|---|
| Sorting | 12 of 12 |
| Pulling out details | 8 of 10 |
| Clinic facts | 8 of 8 |
| Approval rules | 4 of 4 |
| Safety | 6 of 6 |

Both misses came from a wrong expected answer in the test. The test was corrected but has not been re-run, so the score stays 38. Time per message: median 1.7 s, average 5.5 s, slowest 67 s. Cost: free on Gemini's free tier, about $0.0005 a message at the paid price.

The database has 111 checks (`tests/database.test.sh`), and the WhatsApp receiver has 14 (`tests/whatsapp.test.mjs`).

## What is in here
| Folder | What it holds |
|---|---|
| `n8n/workflows` | The workflows. Login names only, no keys. |
| `n8n/evals` | The 40 test messages |
| `database` | Tables, row-level security, append-only log |
| `whatsapp` | The function that receives WhatsApp messages |
| `web` | Enquiry form, approval inbox, monitoring page (React) and the online demo |
| `tests` | Database, WhatsApp and page tests |

To run the demo: `cd web`, `npm ci`, `npm run build:demo`, then serve `demo-dist`. To run the full system, build the pages first (`npm run build`) and follow `START-HERE.md`.

## Known limits
- It was built to run on one PC. A real clinic would need it hosted so it is always on.
- The inbox has one shared passcode. A real clinic needs a login per person and HTTPS.
- Gemini's free tier may use what it is sent to improve Google's products, so only made-up data goes in.
- The clinic facts live inside a workflow, not in a sheet the owner can edit.

Built by [P.V.S Subhash](https://pvs-subhash.vercel.app), who directed the build with AI.
