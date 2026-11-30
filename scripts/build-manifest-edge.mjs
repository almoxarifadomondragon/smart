import {build} from 'esbuild';
await build({entryPoints:['supabase/functions/send-manifest/index.ts'],outfile:'tmp/manifest-edge-bundle.js',bundle:true,format:'esm',platform:'neutral',target:'esnext',external:['npm:*','node:*','https://*'],minify:true,legalComments:'inline'});
console.log('Bundle do romaneio gerado em tmp/manifest-edge-bundle.js');
