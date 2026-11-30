package in.vedora.app;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.CookieManager;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;

public final class MainActivity extends Activity {
    private static final String ORIGIN = BuildConfig.SERVER_ORIGIN;
    private static final int FILE_PICKER = 47;
    private WebView browser;
    private LinearLayout offline;
    private ProgressBar progress;
    private ValueCallback<Uri[]> fileCallback;
    private Uri origin;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        origin = Uri.parse(ORIGIN);
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.rgb(255,249,240));
        browser = new WebView(this);
        browser.setBackgroundColor(Color.rgb(255,249,240));
        root.addView(browser,new FrameLayout.LayoutParams(-1,-1));
        if (Build.VERSION.SDK_INT >= 35) {
            root.setOnApplyWindowInsetsListener((view, insets) -> {
                android.graphics.Insets bars = insets.getInsets(android.view.WindowInsets.Type.systemBars() | android.view.WindowInsets.Type.displayCutout() | android.view.WindowInsets.Type.ime());
                view.setPadding(bars.left,bars.top,bars.right,bars.bottom);
                return insets;
            });
        }
        offline = new LinearLayout(this);
        offline.setOrientation(LinearLayout.VERTICAL);
        offline.setGravity(android.view.Gravity.CENTER);
        offline.setPadding(36,36,36,36);
        offline.setBackgroundColor(Color.rgb(255,249,240));
        TextView title = new TextView(this);
        title.setText(getString(R.string.app_name) + "\nPlease reconnect");
        title.setTextSize(25); title.setTextColor(Color.rgb(130,31,53)); title.setGravity(android.view.Gravity.CENTER);
        TextView message = new TextView(this);
        message.setText("We couldn't connect. Please check your internet connection and try again.");
        message.setGravity(android.view.Gravity.CENTER); message.setPadding(0,24,0,24);
        Button retry = new Button(this); retry.setText("Try again");
        retry.setOnClickListener(v -> { offline.setVisibility(View.GONE); browser.loadUrl(ORIGIN + BuildConfig.START_PATH); });
        offline.addView(title); offline.addView(message); offline.addView(retry);
        root.addView(offline,new FrameLayout.LayoutParams(-1,-1)); offline.setVisibility(View.GONE);
        progress = new ProgressBar(this,null,android.R.attr.progressBarStyleHorizontal);
        FrameLayout.LayoutParams bar = new FrameLayout.LayoutParams(-1,8,android.view.Gravity.TOP);
        root.addView(progress,bar);
        setContentView(root);
        WebSettings settings = browser.getSettings();
        settings.setJavaScriptEnabled(true); settings.setDomStorageEnabled(true);
        settings.setAllowFileAccess(false); settings.setAllowContentAccess(false);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setSupportMultipleWindows(false);
        settings.setJavaScriptCanOpenWindowsAutomatically(false);
        if (Build.VERSION.SDK_INT >= 26) settings.setSafeBrowsingEnabled(true);
        CookieManager.getInstance().setAcceptCookie(true);
        // Gateway compatibility requires testing. Only HTTPS and exact approved main-frame origins stay in this WebView.
        CookieManager.getInstance().setAcceptThirdPartyCookies(browser,true);
        WebView.setWebContentsDebuggingEnabled(BuildConfig.DEBUG);
        browser.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                return request.isForMainFrame() && route(request.getUrl());
            }
            @Override public boolean shouldOverrideUrlLoading(WebView view, String url) { return route(Uri.parse(url)); }
            @Override public void onReceivedError(WebView view,WebResourceRequest request,WebResourceError error) {
                if(request.isForMainFrame() && isApp(request.getUrl())) showOffline();
            }
            @Override public void onReceivedHttpError(WebView view,WebResourceRequest request,WebResourceResponse error) {
                if(request.isForMainFrame() && isApp(request.getUrl()) && error.getStatusCode()>=500) showOffline();
            }
            // Default SSL error handling cancels navigation. Never bypass a certificate error.
            @Override public void onPageFinished(WebView view,String url) { progress.setVisibility(View.GONE); }
        });
        browser.setWebChromeClient(new WebChromeClient() {
            @Override public void onProgressChanged(WebView view,int value) {
                progress.setProgress(value); progress.setVisibility(value>=100 ? View.GONE : View.VISIBLE);
            }
            @Override public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> callback, FileChooserParams params) {
                if (!isApp(Uri.parse(view.getUrl()==null ? "" : view.getUrl()))) return false;
                if (fileCallback!=null) fileCallback.onReceiveValue(null);
                fileCallback=callback;
                Intent picker=new Intent(Intent.ACTION_GET_CONTENT).setType("image/*").addCategory(Intent.CATEGORY_OPENABLE);
                try { startActivityForResult(Intent.createChooser(picker,"Select a QR image"),FILE_PICKER); }
                catch(ActivityNotFoundException e){ fileCallback.onReceiveValue(null);fileCallback=null; }
                return true;
            }
        });
        if (state==null || browser.restoreState(state)==null) browser.loadUrl(ORIGIN + BuildConfig.START_PATH);
    }
    private boolean isApp(Uri u) {
        return "https".equalsIgnoreCase(u.getScheme()) && origin.getHost().equalsIgnoreCase(u.getHost()) && (u.getPort()==-1 || u.getPort()==443) && u.getUserInfo()==null;
    }
    private void showOffline() { offline.setVisibility(View.VISIBLE); progress.setVisibility(View.GONE); }
    private boolean route(Uri u) {
        if (isApp(u)) return false;
        String scheme=u.getScheme(), host=u.getHost();
        if (scheme==null) return true;
        if ("https".equalsIgnoreCase(scheme) && u.getUserInfo()==null && (u.getPort()==-1 || u.getPort()==443) && host!=null && (host.equalsIgnoreCase("api.razorpay.com") || host.equalsIgnoreCase("checkout.razorpay.com"))) return false;
        Intent i;
        if ("tel".equals(scheme)) i=new Intent(Intent.ACTION_DIAL,u);
        else if ("upi".equals(scheme) && "pay".equals(u.getHost())) i=new Intent(Intent.ACTION_VIEW,u);
        else if ("https".equalsIgnoreCase(scheme) && u.getUserInfo()==null) i=new Intent(Intent.ACTION_VIEW,u);
        else if ("mailto".equals(scheme)) i=new Intent(Intent.ACTION_SENDTO,u);
        else return true;
        try { startActivity(i); } catch (ActivityNotFoundException e) { new AlertDialog.Builder(this).setMessage("No compatible application is installed.").setPositiveButton("OK",null).show(); }
        return true;
    }
    @Override protected void onActivityResult(int requestCode,int resultCode,Intent data) {
        super.onActivityResult(requestCode,resultCode,data);
        if(requestCode==FILE_PICKER && fileCallback!=null){
            fileCallback.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(resultCode,data));fileCallback=null;
        }
    }
    @Override protected void onSaveInstanceState(Bundle state){browser.saveState(state);super.onSaveInstanceState(state);}
    @Override public void onBackPressed(){if(browser.canGoBack())browser.goBack();else super.onBackPressed();}
    @Override protected void onDestroy(){if(fileCallback!=null){fileCallback.onReceiveValue(null);fileCallback=null;} if(browser!=null){((ViewGroup)browser.getParent()).removeView(browser);browser.destroy();}super.onDestroy();}
}
