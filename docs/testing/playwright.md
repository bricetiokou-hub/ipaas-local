# Guide Tests Playwright

## Vue d'ensemble

Les tests Playwright vérifient les interfaces utilisateur des composants iPaaS : Kafka UI, MinIO Console, NiFi UI, Flink Dashboard, APISIX Dashboard et OpenMetadata.

## Installation

```bash
# Depuis la racine du projet
cd tests/
npm install
npx playwright install chromium

# Ou installation globale
npm install -g @playwright/test
playwright install
```

## Structure des tests

```
tests/
├── playwright.config.ts
├── fixtures/
│   └── auth.ts              # Helpers d'authentification
├── pages/
│   ├── kafka-ui.page.ts
│   ├── minio.page.ts
│   ├── nifi.page.ts
│   └── openmetadata.page.ts
└── specs/
    ├── kafka-ui.spec.ts
    ├── minio.spec.ts
    ├── nifi.spec.ts
    ├── flink.spec.ts
    ├── apisix.spec.ts
    └── e2e-flows.spec.ts
```

## Configuration

```typescript
// playwright.config.ts
import { defineConfig, devices } from '@playwright/test';

export default defineConfig({
  testDir: './specs',
  timeout: 60000,
  retries: 2,
  reporter: [
    ['html', { outputFolder: '../reports/html' }],
    ['json', { outputFile: '../reports/results.json' }],
  ],
  use: {
    baseURL: 'http://localhost',
    screenshot: 'only-on-failure',
    video: 'retain-on-failure',
    trace: 'on-first-retry',
  },
  projects: [
    {
      name: 'chromium',
      use: { ...devices['Desktop Chrome'] },
    },
  ],
});
```

## Exemples de tests

### Test Kafka UI

```typescript
// specs/kafka-ui.spec.ts
import { test, expect } from '@playwright/test';

test.describe('Kafka UI', () => {
  test('affiche les topics iPaaS', async ({ page }) => {
    await page.goto('http://kafka-ui.ipaas.local');

    // Attendre le chargement
    await page.waitForSelector('[data-testid="topic-list"]', { timeout: 10000 });

    // Vérifier les topics attendus
    const topics = ['exchange.erp.finance', 'exchange.iot.telemetrie', 'exchange.partenaire.commandes'];

    for (const topic of topics) {
      await expect(page.locator(`text=${topic}`)).toBeVisible();
    }
  });

  test('affiche les consumer groups', async ({ page }) => {
    await page.goto('http://kafka-ui.ipaas.local/consumer-groups');
    await expect(page.locator('text=nifi-consumer-group')).toBeVisible();
    await expect(page.locator('text=flink-consumer-group')).toBeVisible();
  });

  test('lag des consumer groups = 0', async ({ page }) => {
    await page.goto('http://kafka-ui.ipaas.local/consumer-groups');
    const lagCell = page.locator('[data-testid="lag-value"]').first();
    await expect(lagCell).toHaveText('0');
  });
});
```

### Test MinIO Console

```typescript
// specs/minio.spec.ts
import { test, expect } from '@playwright/test';

test.describe('MinIO Console', () => {
  test.beforeEach(async ({ page }) => {
    await page.goto('http://minio.ipaas.local');
    await page.fill('[data-testid="access-key"]', 'minioadmin');
    await page.fill('[data-testid="secret-key"]', 'MinIO@dmin123');
    await page.click('[data-testid="login-button"]');
    await page.waitForURL('**/browser');
  });

  test('affiche les 4 buckets iPaaS', async ({ page }) => {
    const buckets = ['raw-data', 'processed-data', 'audit-logs', 'backups'];
    for (const bucket of buckets) {
      await expect(page.locator(`text=${bucket}`)).toBeVisible();
    }
  });

  test('upload et téléchargement de fichier', async ({ page }) => {
    await page.click('text=raw-data');
    // Upload
    const fileInput = page.locator('input[type="file"]');
    await fileInput.setInputFiles({
      name: 'test.json',
      mimeType: 'application/json',
      buffer: Buffer.from('{"test": "playwright"}'),
    });
    await expect(page.locator('text=test.json')).toBeVisible();
  });
});
```

### Test E2E — Flux ERP→Finance

```typescript
// specs/e2e-flows.spec.ts
import { test, expect, request } from '@playwright/test';

test('flux ERP vers Finance — end-to-end', async ({ page }) => {
  const apiContext = await request.newContext();

  // 1. Envoyer une commande via app-erp
  const response = await apiContext.post('http://localhost:7001/commandes', {
    data: {
      produit: 'SKU-001',
      quantite: 3,
      client_id: 'CLIENT-TEST-001',
    },
  });
  expect(response.status()).toBe(201);
  const commande = await response.json();
  const commandeId = commande.commande_id;

  // 2. Vérifier le message dans Kafka UI
  await page.goto('http://kafka-ui.ipaas.local');
  await page.click('text=exchange.erp.finance');
  await page.waitForSelector(`text=${commandeId}`, { timeout: 10000 });

  // 3. Attendre la facturation (NiFi processing)
  await page.waitForTimeout(3000);

  // 4. Vérifier la facture dans app-finance
  const factureResp = await apiContext.get(
    `http://localhost:7002/factures?commande_id=${commandeId}`
  );
  expect(factureResp.status()).toBe(200);
  const factures = await factureResp.json();
  expect(factures.length).toBeGreaterThan(0);

  // 5. Vérifier l'archivage MinIO
  await page.goto('http://minio.ipaas.local/browser/raw-data');
  // Chercher le dossier du jour
  const today = new Date().toISOString().slice(0, 10).replace(/-/g, '/');
  await expect(page.locator(`text=erp/${today}`)).toBeVisible();
});
```

## Lancer les tests

```bash
# Tous les tests
npx playwright test

# Un fichier spécifique
npx playwright test specs/kafka-ui.spec.ts

# En mode UI (interactif)
npx playwright test --ui

# En mode headed (voir le navigateur)
npx playwright test --headed

# Avec rapport HTML
npx playwright test --reporter=html
# Ouvrir le rapport
npx playwright show-report
```

## Intégration CI/CD

```yaml
# Dans .github/workflows/validate.yml
  playwright-tests:
    name: Playwright E2E Tests
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with:
          node-version: '20'
      - name: Install dependencies
        run: cd tests && npm ci
      - name: Install Playwright
        run: cd tests && npx playwright install --with-deps chromium
      - name: Run Playwright tests
        run: cd tests && npx playwright test --reporter=github
      - uses: actions/upload-artifact@v4
        if: failure()
        with:
          name: playwright-report
          path: reports/html/
```
